# Part 1 — Fixing the `modules/assets` Terraform module

The module provisions a private S3 asset bucket and the IRSA role an EKS
service account uses to read it. The original (buggy) version is preserved
verbatim in commit `46e75ff`; each fix below landed in its own commit.

## Approach

1. **Plan blockers:** fix what breaks `terraform validate` / `plan`
   (Bugs 1–2).
2. **Trivy findings:** run `trivy config` on the now-valid module and fix
   every finding (Bugs 3–8). Re-run until it's clean.
3. **Manual review:** issues no tool flagged (Bugs 9–11).

**Why this order:** Trivy on the original code reports 9 findings. With only
the role reference fixed, it reports 10. The `s3:*` policy (`AWS-0345`) is
invisible until Trivy can link the policy to its role. Scanning code that
doesn't validate gives an incomplete result.

## Summary

### A. Plan blockers (found by `terraform validate`)

| # | Bug | Impact | Fix |
|---|-----|--------|-----|
| 1 | Reference to undeclared resource `aws_iam_role.reader` | `plan` fails | Reference `aws_iam_role.assets_reader` |
| 2 | `data.aws_iam_policy_document.irsa` not declared in module scope | `plan` fails | Trust policy scoped by `sub` + `aud` |

### B. Trivy findings (found by `trivy config`)

| # | Bug | Trivy ID | Fix |
|---|-----|----------|-----|
| 3 | `acl = "public-read"` on a bucket meant to be private | AWS-0092 (HIGH) | Remove ACL; `BucketOwnerEnforced` ownership controls |
| 4 | No S3 public access block | AWS-0086/0087/0091/0093 (HIGH), 0094 (LOW) | Public access block, all four flags `true` |
| 5 | Reader policy grants `s3:*` on `*` (the silent misconfiguration) | AWS-0345 (HIGH) | `s3:ListBucket` on the bucket, `s3:GetObject` on `bucket/*` |
| 6 | No encryption with a customer-managed key | AWS-0132 (HIGH) | SSE-KMS with a rotating CMK; `kms:Decrypt` via S3 only for the reader |
| 7 | No versioning | AWS-0090 (MEDIUM) | Versioning + lifecycle (expire noncurrent, abort stale MPU) |
| 8 | No access logging | AWS-0089 (LOW) | Mandatory `aws_s3_bucket_logging` to an env-owned log bucket |

### C. Found by manual review (not flagged by Trivy)

| # | Bug | Impact | Fix |
|---|-----|--------|-----|
| 9 | Plain-HTTP requests allowed | Breaks "HTTPS everywhere" | Bucket policy denying `aws:SecureTransport = false` |
| 10 | No `required_providers` / version pin | Silent provider drift | `versions.tf`: Terraform `>= 1.9`, AWS `~> 6.0` |
| 11 | No outputs, undocumented inputs, no tags | Module unusable by callers; bad input fails late | `outputs.tf`, input descriptions + validation, `tags` |

---

# A. Plan blockers

## Bug 1 — Reference to an undeclared resource

**What it was.** `aws_iam_role_policy.assets_read` attached itself to
`aws_iam_role.reader.id`, but the role is declared as
`aws_iam_role.assets_reader`.

**What it caused.** `terraform validate` / `plan` fail outright:

```text
│ Error: Reference to undeclared resource
│
│   on main.tf line 13, in resource "aws_iam_role_policy" "assets_read":
│   13:   role = aws_iam_role.reader.id
│
│ A managed resource "aws_iam_role" "reader" has not been declared in the root module.
```

**Fix.** `role = aws_iam_role.assets_reader.id`.

I fixed the reference rather than renaming the resource to `reader`. A
resource's name is its address in state: renaming it would make Terraform
destroy and recreate the role on an existing deployment (unless paired with
a `moved {}` block).

## Bug 2 — IRSA trust-policy data source not in module scope

**What it was.** `assume_role_policy = data.aws_iam_policy_document.irsa.json`
references a data source that does not exist in the module.

**What it caused.**

```text
│ Error: Reference to undeclared resource
│
│   on main.tf line 9, in resource "aws_iam_role" "assets_reader":
│    9:   assume_role_policy = data.aws_iam_policy_document.irsa.json
│
│ A data resource "aws_iam_policy_document" "irsa" has not been declared in the root module.
```

**Why I didn't just "assume it exists".** The brief says to assume it is
defined elsewhere. In Terraform, though, names resolve per *module*: a data
source in a caller or a sibling module is invisible here. "Elsewhere" can only
mean another file of the same module, so I defined it in `irsa.tf`.

**Fix.** `irsa.tf` builds the trust policy from three new inputs
(`oidc_provider_arn`, `service_account_namespace`, `service_account_name`):

- `Federated` principal = the cluster's OIDC provider.
- `StringEquals <issuer>:sub = system:serviceaccount:<ns>:<sa>`. Without it,
  **any** service account in the cluster could assume the role. This is the
  most common IRSA misconfiguration.
- `StringEquals <issuer>:aud = sts.amazonaws.com`. Rejects tokens minted for
  other audiences.

All three inputs are validated (ARN format; Kubernetes naming rules for the
namespace and service account), so a typo fails at plan time instead of
producing a role nothing can assume.

# B. Trivy findings

## Bug 3 — Public-read ACL on a "private" bucket

**What it was.** `acl = "public-read"` on `aws_s3_bucket.assets`.

**What it caused.**
- *Intent:* every object in the bucket is world-readable by anyone who can
  guess or enumerate a key, which contradicts "private asset bucket".
  Trivy flags it as `AWS-0092 (HIGH): Bucket has a public ACL`.
- *Latent apply failure:* since April 2023 new buckets default to
  `ObjectOwnership = BucketOwnerEnforced` (ACLs disabled) with Block Public
  Access on. `plan` succeeds, but `apply` would fail with
  `AccessControlListNotSupported`. So the module "plans green" and still
  breaks at apply time.
- *Deprecation:* the inline `acl` argument is deprecated in AWS provider v4+
  (`terraform validate` warns).

**Fix.** Removed the ACL. Added `aws_s3_bucket_ownership_controls` with
`BucketOwnerEnforced`, so ACLs are disabled outright and access is governed
only by IAM and bucket policy. Stating the default explicitly prevents drift
and documents intent.

## Bug 4 — No public access block

**What it was.** No `aws_s3_bucket_public_access_block`.

**What it caused.** Nothing at the bucket level stopped a future public ACL
or bucket policy (by hand, another module, or a compromised principal) from
exposing the data. Trivy: `AWS-0086`, `0087`, `0091`, `0093` (HIGH), `0094`
(LOW).

**Fix.** `aws_s3_bucket_public_access_block` with `block_public_acls`,
`block_public_policy`, `ignore_public_acls`, and `restrict_public_buckets`
all `true`. Account-level BPA should also be on (an account baseline concern,
noted in SECURITY.md), but the bucket-level block keeps this module safe
regardless of account state.

## Bug 5 — "Reader" role has `s3:*` on `*`

**What it was.**

```hcl
Statement = [{ Effect = "Allow", Action = "s3:*", Resource = "*" }]
```

**What it caused.** It plans and applies without a single error or warning,
which is what makes it dangerous. A role named `assets-reader` could instead:

- write, overwrite, or delete objects in **every bucket in the account**
  (Terraform state, backups, logs, other tenants' data);
- change bucket policies or ACLs, or delete public access blocks, which
  undoes Bugs 3 and 4 from inside the cluster;
- delete buckets.

Because IRSA hands these credentials to a pod, any RCE in that workload
becomes account-wide S3 compromise. Trivy: `AWS-0345 (HIGH)`. It is only
detected once Bug 1 is fixed (see Approach).

**Fix.** The policy is now an `aws_iam_policy_document`, written as HCL
instead of hand-built JSON, with two statements:

| Action | Resource | Why |
|---|---|---|
| `s3:ListBucket` | `arn:aws:s3:::<bucket>` | Lets the app tell 404 from 403 and list asset prefixes. It is a *bucket*-level action, so it needs the bucket ARN. |
| `s3:GetObject` | `arn:aws:s3:::<bucket>/*` | Read objects. It is an *object*-level action, so it needs the `/*` ARN. |

A common mistake is putting both actions on the same ARN, so they silently
don't apply. The policy also got an explicit `name` (it previously relied on
a random suffix), and the role got a `description`.

## Bug 6 — No customer-managed encryption key

**What it was / caused.** S3 encrypts with SSE-S3 by default, but that key
cannot be scoped, audited per principal, or revoked. Trivy: `AWS-0132`
(HIGH).

**Fix.** A dedicated `aws_kms_key` with `enable_key_rotation = true` and an
alias, used as the bucket's default SSE-KMS key with
`bucket_key_enabled = true`, which cuts KMS request cost for read-heavy asset
traffic by ~99%. Because objects are now KMS-encrypted, the reader role got
`kms:Decrypt` on **this key only**, conditioned on
`kms:ViaService = s3.<region>.amazonaws.com`, so the pod cannot use the key
to decrypt arbitrary ciphertext outside S3.

**Trade-off.** For an assets bucket, S3's default encryption (SSE-S3) would
be enough: no key to manage, no KMS permissions, no KMS cost. I chose a
customer-managed key deliberately for this exercise, to work through the full
setup: key, rotation, bucket default encryption, Bucket Keys, and the
matching `kms:Decrypt` on the reader role. The cost of that choice: KMS
charges apply ([AWS KMS pricing](https://aws.amazon.com/kms/pricing/)),
every reader needs `kms:Decrypt` and every writer `kms:GenerateDataKey`, and
deleting the key makes all objects unreadable, which is why the deletion
window defaults to the 30-day maximum. Keeping SSE-S3 and suppressing Trivy
`AWS-0132` with a written justification would also have been a valid choice.

## Bug 7 — No versioning

**What it was / caused.** An accidental overwrite or a bad asset deploy was
unrecoverable. Trivy: `AWS-0090` (MEDIUM).

**Fix.** Versioning enabled, plus a lifecycle rule that expires noncurrent
versions after `noncurrent_version_retention_days` (default 30) and aborts
incomplete multipart uploads after 7 days, so versioning can't silently grow
the bill.

## Bug 8 — No access logging

**What it was / caused.** There was no audit trail of who read what. Trivy:
`AWS-0089` (LOW).

**Fix.** `aws_s3_bucket_logging` is **mandatory**: the module requires
`access_log_bucket`, which is owned at the environment level and shared
across buckets. I first made it optional (`count` on a nullable variable),
but an asset bucket in a multi-tenant platform shouldn't be able to opt out
of an audit trail, and a required input beats a scanner suppression. The
input is validated: it must be a valid S3 bucket name and a different bucket
from `bucket_name`.

# C. Found by manual review

## Bug 9 — Plain HTTP allowed

**What it was / caused.** Nothing stopped `http://` S3 requests, and the
platform baseline is "HTTPS everywhere".

**Fix.** A bucket policy with a `Deny` on `s3:*` when
`aws:SecureTransport = false`. It `depends_on` the public access block to
avoid the known race between PAB and policy application. (A `Deny` with
`Principal: *` is not a "public" policy, so it coexists with
`block_public_policy`.)

## Bug 10 — No provider version constraints

The original had no `terraform {}` block, so `init` would accept any AWS
provider major version, including future ones with breaking schema changes
(v4 already moved `acl`, `versioning`, etc. into separate resources).
*Fix:* `versions.tf` pins `required_version >= 1.9.0`, needed for
validations that reference another variable (`access_log_bucket` vs
`bucket_name`; added in Terraform 1.9.0), and `hashicorp/aws ~> 6.0`, needed for
`data.aws_region.region`. Lock files are committed in the *root* modules
(`envs/*`, `examples/*`), not in this reusable module.

## Bug 11 — Module interface: no outputs, no input validation, no tags

**What it was.** Two bare `type = string` variables and no outputs.

**What it caused.**
- No `outputs`: a caller cannot get the role ARN, which the Kubernetes
  ServiceAccount needs as its `eks.amazonaws.com/role-arn` annotation, so
  the IRSA role is unusable from Part 2 without hard-coding ARNs.
- An invalid bucket name or `env` only fails at **apply**, halfway through
  creating resources.
- No tags, so no cost allocation or ownership on the bucket, key, or role.

**Fix.**
- `outputs.tf`: `bucket_name`, `bucket_arn`, `kms_key_arn`,
  `reader_role_arn`, `reader_role_name`.
- Every input has a `description`. `bucket_name` is validated against S3
  naming rules, `env` against a short slug (it becomes part of an IAM role
  name, max 64 chars), and `oidc_provider_arn` against the ARN format.
- A `tags` input applied to the bucket, key, and role. It is merged with
  the provider's `default_tags`, which the environments set (Part 2).
