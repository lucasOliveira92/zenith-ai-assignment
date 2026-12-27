# Part 1 — Fixing the `modules/assets` Terraform module

The module provisions a private S3 asset bucket and the IRSA role an EKS
service account uses to read it. The original (buggy) version is preserved
verbatim in commit `46e75ff`; each fix below landed in its own commit.

## Approach

1. **Make it plan:** fix the bug that breaks `terraform validate` / `plan`
   (#1), and define the IRSA trust policy the brief says to assume (#2).
2. **Trivy findings:** run `trivy config` on the now-valid module and fix
   every finding (#3–#8). Re-run until it's clean.
3. **Additional hardening:** issues no tool flagged (#9–#11).

**Why this order:** Trivy (`0.77.0`) on the original code reports 9 findings. With only
the role reference fixed, it reports 10. The `s3:*` policy (`AWS-0345`) is
invisible until Trivy can link the policy to its role. Scanning code that
doesn't validate gives an incomplete result.

The brief's three bug types map to: plan fails outright → #1; silently
misconfigured resource → #5; scanner-flagged security issue → #3.

## Plan output

`terraform plan` runs offline from [`examples/assets`](../examples/assets/)
(stubbed credentials and placeholder IDs, disclosed in its README). Full
output: [`docs/plans/part-1-assets.plan.txt`](plans/part-1-assets.plan.txt).

```text
Plan: 13 to add, 0 to change, 0 to destroy.
```

The S3 read policy and the TLS bucket policy are rendered in full in the
plan. Only the KMS decrypt policy shows as "read during apply": it
references the key ARN, which contains an ID generated at creation.

### Why the bucket ARN is built from the name

Terraform postpones reading a data source until apply when it "directly
depends on a Terraform-managed resource that is configured to change in the
current plan"
([data sources](https://developer.hashicorp.com/terraform/language/data-sources)).
The policies originally referenced `aws_s3_bucket.assets.arn`, so their JSON
was unknown at plan time: missing from the plan output, and not checkable by
plan-only tests.

Options considered:

- **Override the bucket and key ARNs in the tests** (`override_resource`
  with `override_during = plan`). In our run the policy JSON stayed unknown,
  consistent with the rule above: the bucket is still being created in the
  plan.
- **Mock provider, or `override_data` on the policy.** A mock provider
  generates random values for computed data source attributes, and
  `override_data` returns values written in the test
  ([mocking](https://developer.hashicorp.com/terraform/language/tests/mocking)).
  Either way the test would check fake data, not the module's policy.
- **Chosen: build the ARN in the module** as
  `arn:<partition>:s3:::<bucket_name>`. The S3 read policy and the bucket
  policy appear in full in the plan and are checked by the tests. The KMS
  decrypt policy is still postponed, because the key ARN contains an ID that
  AWS generates.

## Tests

`modules/assets/tests/assets.tftest.hcl` runs 9 plan-only checks (`terraform
test`, placeholder credentials, no AWS account):

| Run | Guards against |
|---|---|
| `bucket_is_private` | #3–#4: ACLs disabled, all four public access block flags on |
| `reader_policy_is_least_privilege` | #5: S3 policy grants exactly `s3:ListBucket` + `s3:GetObject`, no `Resource = "*"` |
| `irsa_trust_is_scoped` | #2: `sub` pinned to the service account, `aud` to STS |
| `encrypted_with_kms` | #6: SSE-KMS default encryption, key rotation on |
| `tls_enforced` | #9: bucket policy denies plain HTTP and TLS < 1.2 |
| `rejects_*` (4 runs) | Input validation: dotted or reserved bucket names, log bucket equal to the assets bucket, invalid namespace |

Checked by reintroducing `s3:*` and `block_public_policy = false`: the
matching runs fail.

```sh
cd modules/assets && terraform init && terraform test
```

## Summary

### A. Bug and assumption (found by `terraform validate`)

| # | Issue | Impact | Fix |
|---|-------|--------|-----|
| 1 | **Bug:** reference to undeclared resource `aws_iam_role.reader` | `plan` fails | Reference `aws_iam_role.assets_reader` |
| 2 | **Assumption:** `data.aws_iam_policy_document.irsa` "defined elsewhere" (per the brief) | `plan` needs it in module scope | Defined in `irsa.tf`; trust scoped by `sub` + `aud` |

### B. Trivy findings (found by `trivy config`)

| # | Finding | Trivy ID | Fix |
|---|-----|----------|-----|
| 3 | `acl = "public-read"` on a bucket meant to be private | AWS-0092 (HIGH) | Remove ACL; `BucketOwnerEnforced` ownership controls |
| 4 | No S3 public access block | AWS-0086/0087/0091/0093 (HIGH), 0094 (LOW) | Public access block, all four flags `true` |
| 5 | Reader policy grants `s3:*` on `*` (the silent misconfiguration) | AWS-0345 (HIGH) | `s3:ListBucket` on the bucket, `s3:GetObject` on `bucket/*` |
| 6 | No encryption with a customer-managed key | AWS-0132 (HIGH) | SSE-KMS with a rotating CMK; `kms:Decrypt` via S3 only for the reader |
| 7 | No versioning | AWS-0090 (MEDIUM) | Versioning + lifecycle (expire noncurrent, abort stale MPU) |
| 8 | No access logging | AWS-0089 (LOW) | `aws_s3_bucket_logging`; log bucket is a required input (design choice) |

### C. Additional hardening (manual review, not flagged by Trivy)

| # | Issue | Impact | Fix |
|---|-----|--------|-----|
| 9 | Plain-HTTP requests allowed | Breaks "HTTPS everywhere" | Bucket policy denying `aws:SecureTransport = false` and TLS < 1.2 |
| 10 | No `required_providers` / version pin | Silent provider drift | `versions.tf`: Terraform `>= 1.9`, AWS `~> 6.0` |
| 11 | No outputs, undocumented inputs, no tags | Module unusable by callers; bad input fails late | `outputs.tf`, input descriptions + validation, `tags` |

---

# A. Bug and assumption

## #1 Bug — Reference to an undeclared resource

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
resource's name is its address in state, so a rename on an existing
deployment would need a
[`moved {}` block](https://developer.hashicorp.com/terraform/language/moved)
to keep Terraform from destroying the role. Fixing the reference avoids the
question entirely.

## #2 Assumption — IRSA trust-policy data source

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

**Not a bug.** The brief says to assume this data source "is defined
elsewhere" and that it doesn't need to be authored. But the brief also
requires `terraform plan` output, and Terraform resolves names per *module*:
a data source in a caller or a sibling module is invisible here. "Elsewhere"
can only be another file of the same module, so `irsa.tf` plays that role.
This follows the brief's rule to stub what `plan` needs and document the
assumption.

**What I defined.** `irsa.tf` builds the trust policy from three new inputs
(`oidc_provider_arn`, `service_account_namespace`, `service_account_name`):

- `Federated` principal = the cluster's OIDC provider.
- `StringEquals <issuer>:sub = system:serviceaccount:<ns>:<sa>`. Without it,
  only the provider and audience are checked, so a token from **any** service
  account in the cluster would match.
- `StringEquals <issuer>:aud = sts.amazonaws.com`. Rejects tokens minted for
  other audiences.

This matches the trust policy in the
[EKS IRSA guide](https://docs.aws.amazon.com/eks/latest/userguide/associate-service-account-role.html).

All three inputs are validated (ARN format; Kubernetes naming rules for the
namespace and service account), so a typo fails at plan time instead of
producing a role nothing can assume.

# B. Trivy findings

## #3 — Public-read ACL on a "private" bucket

**What it was.** `acl = "public-read"` on `aws_s3_bucket.assets`.

**What it caused.**
- *Intent:* every object in the bucket is world-readable by anyone who can
  guess or enumerate a key, which contradicts "private asset bucket".
  Trivy flags it as `AWS-0092 (HIGH): Bucket has a public ACL`.
- *Conflicts with S3 defaults:* new buckets have ACLs disabled
  ([Object Ownership](https://docs.aws.amazon.com/AmazonS3/latest/userguide/about-object-ownership.html))
  and don't allow public access
  ([Block Public Access](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html))
  by default. A public ACL works against both.
- *Deprecation:* `terraform validate` warns:
  `acl is deprecated. Use the aws_s3_bucket_acl resource instead.`

**Fix.** Removed the ACL. Added `aws_s3_bucket_ownership_controls` with
`BucketOwnerEnforced`, so ACLs are disabled outright and access is governed
only by IAM and bucket policy. Stating the default explicitly makes drift
visible in `plan` and documents intent.

## #4 — No public access block

**What it was.** No `aws_s3_bucket_public_access_block`.

**What it caused.** Nothing at the bucket level stopped a future public ACL
or bucket policy (by hand, another module, or a compromised principal) from
exposing the data. Trivy: `AWS-0086`, `0087`, `0091`, `0093` (HIGH), `0094`
(LOW).

**Fix.** `aws_s3_bucket_public_access_block` with `block_public_acls`,
`block_public_policy`, `ignore_public_acls`, and `restrict_public_buckets`
all `true`. AWS recommends turning on all four settings for the account and
for each bucket
([Block Public Access](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html)).
Account level is outside this module's scope; the bucket-level block doesn't
depend on it.

## #5 — "Reader" role has `s3:*` on `*`

**What it was.**

```hcl
Statement = [{ Effect = "Allow", Action = "s3:*", Resource = "*" }]
```

**What it caused.** It passes `validate` and `plan` without a single error
or warning, which is what makes it dangerous. Unless something else denies it
(a bucket policy, an SCP), a role named `assets-reader` could:

- write, overwrite, or delete objects in **every bucket in the account**
  (Terraform state, backups, logs, other tenants' data);
- change bucket policies or ACLs, or delete public access blocks, which
  undoes #3 and #4 from inside the cluster;
- delete buckets.

Because IRSA hands these credentials to a pod, any RCE in that workload
becomes account-wide S3 compromise. Trivy: `AWS-0345 (HIGH)`. It is only
detected once #1 is fixed (see Approach).

**Fix.** The policy is now an `aws_iam_policy_document`, written as HCL
instead of hand-built JSON, with two statements:

| Action | Resource | Why |
|---|---|---|
| `s3:ListBucket` | `arn:aws:s3:::<bucket>` | List objects. Without it, a missing object returns `403` instead of `404` ([GetObject](https://docs.aws.amazon.com/AmazonS3/latest/API/API_GetObject.html)). |
| `s3:GetObject` | `arn:aws:s3:::<bucket>/*` | Read objects. |
| `kms:Decrypt` (separate `assets-kms-decrypt` policy) | the bucket's KMS key | Needed to read SSE-KMS objects (see #6). |

`ListBucket` is a bucket operation and `GetObject` an object operation, and
the `Resource` must match: the bucket ARN for the first, the object ARN for
the second
([S3 policy actions](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-with-s3-policy-actions.html)).
The policy also got an explicit `name` (if omitted, Terraform assigns a
random one), and the role got a `description`.

## #6 — No customer-managed encryption key

**What it was / caused.** S3 encrypts new objects with SSE-S3 by default
(since January 5, 2023), but those keys are managed by S3. AWS points to
SSE-KMS "if you need more control over your encryption keys, such as
managing key rotation and access policy grants"
([default encryption](https://docs.aws.amazon.com/AmazonS3/latest/userguide/default-bucket-encryption.html)).
Trivy: `AWS-0132` (HIGH).

**Fix.** A dedicated `aws_kms_key` with `enable_key_rotation = true` and an
alias, used as the bucket's default SSE-KMS key with
`bucket_key_enabled = true`. AWS states Bucket Keys can reduce KMS request
costs by up to 99%
([S3 Bucket Keys](https://docs.aws.amazon.com/AmazonS3/latest/userguide/bucket-key.html)).
Downloading an SSE-KMS object requires `kms:Decrypt` on the key
([SSE-KMS](https://docs.aws.amazon.com/AmazonS3/latest/userguide/UsingKMSEncryption.html)),
so the reader role got `kms:Decrypt` on **this key only**, conditioned on
`kms:ViaService = s3.<region>.amazonaws.com`, which limits use of the key to
requests coming from S3
([kms:ViaService](https://docs.aws.amazon.com/kms/latest/developerguide/conditions-kms.html#conditions-kms-via-service)).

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

## #7 — No versioning

**What it was / caused.** An accidental overwrite or a bad asset deploy was
unrecoverable. Trivy: `AWS-0090` (MEDIUM).

**Fix.** Versioning enabled, plus a lifecycle rule that expires noncurrent
versions after `noncurrent_version_retention_days` (default 30) and aborts
incomplete multipart uploads after 7 days, so versioning can't silently grow
the bill.

## #8 — No access logging

**What it was / caused.** There was no audit trail of who read what. Trivy:
`AWS-0089` (LOW).

**Fix.** `aws_s3_bucket_logging`, sending logs to `access_log_bucket`, a
bucket owned at the environment level and shared across buckets. Nothing
requires logging (Trivy rates it LOW); making `access_log_bucket` a required
input is my design choice. I first made it optional (`count` on a nullable
variable), but chose required: an asset bucket in a multi-tenant platform
shouldn't be able to opt out of an audit trail, and a required input is
simpler than a scanner suppression. The
input is validated: it must be a valid S3 bucket name and a different bucket
from `bucket_name`.

# C. Additional hardening (manual review)

## #9 — Plain HTTP allowed

**What it was / caused.** Nothing stopped `http://` S3 requests, and the
platform baseline is "HTTPS everywhere".

**Fix.** A bucket policy with two `Deny` statements on `s3:*` for every
principal (`*`):

- `aws:SecureTransport = false`: rejects plain-HTTP requests. AWS recommends
  this ([S3 security best practices](https://docs.aws.amazon.com/AmazonS3/latest/userguide/security-best-practices.html)),
  and the statement is the same as AWS's
  ["Restrict access to only HTTPS requests"](https://docs.aws.amazon.com/AmazonS3/latest/userguide/example-bucket-policies.html#example-bucket-policies-HTTP-HTTPS)
  example and the remediation for Security Hub control
  [S3.5](https://docs.aws.amazon.com/securityhub/latest/userguide/s3-controls.html#s3-5)
  (CIS AWS Foundations Benchmark 2.1.1).
- `s3:TlsVersion < 1.2`: rejects outdated TLS, following AWS's
  ["Requiring a minimum TLS version"](https://docs.aws.amazon.com/AmazonS3/latest/userguide/amazon-s3-policy-keys.html#example-object-tls-version)
  example (applied to `s3:*` instead of only `PutObject`).

`depends_on` makes Terraform apply the public access block before the bucket
policy.

**Why `Principal: "*"` doesn't conflict with the public access block.** AWS
has no explicit statement on Deny-only policies, but its own baseline
requires both on the same bucket: Security Hub S3.5 requires this policy and
[S3.8](https://docs.aws.amazon.com/securityhub/latest/userguide/s3-controls.html#s3-8)
requires `blockPublicPolicy = true`. Only a real `apply` would confirm it;
this submission stops at `plan`.

**Lock-out risk.** A `Deny` on `*` also applies to administrators: a wrong
condition (e.g. `true` instead of `false`) would block all access to the
bucket, Terraform included. AWS documents the recovery: sign in as the
account root user and delete the bucket policy (or use a privileged session
for an AWS Organizations member account)
([S3 403 troubleshooting](https://docs.aws.amazon.com/AmazonS3/latest/userguide/troubleshoot-403-errors.html)).

## #10 — No provider version constraints

The original had no `terraform {}` block, so `init` would accept any AWS
provider major version, including future ones with breaking schema changes.
v4 is an example: it made `acl`, `versioning` and other `aws_s3_bucket`
arguments read-only in favour of separate resources
([v4 upgrade guide](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/guides/version-4-upgrade)).
*Fix:* `versions.tf` pins `required_version >= 1.9.0`, needed for
validations that reference another variable (`access_log_bucket` vs
`bucket_name`; added in Terraform 1.9.0 per its
[changelog](https://github.com/hashicorp/terraform/blob/v1.9/CHANGELOG.md)),
and `hashicorp/aws ~> 6.0`, needed for `data.aws_region.region`. Lock files are committed in the *root* modules
(`envs/*`, `examples/*`), not in this reusable module.

## #11 — Module interface: no outputs, no input validation, no tags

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
- Every input has a `description`. `bucket_name` and `access_log_bucket`
  follow the
  [S3 bucket naming rules](https://docs.aws.amazon.com/AmazonS3/latest/userguide/bucketnamingrules.html)
  (length, characters, reserved prefixes and suffixes), with one deliberate
  extra restriction: no periods, because AWS notes they prevent
  virtual-host-style addressing over HTTPS, which conflicts with the
  TLS-only policy (#9). `env` is validated as a short slug (it becomes
  part of an IAM role name, max 64 characters per
  [IAM quotas](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_iam-quotas.html)),
  and `oidc_provider_arn` against the ARN format.
- A `tags` input applied to the bucket, key, and role. It is merged with
  the provider's `default_tags`, which the environments set (Part 2).
