# Part 1 — Fixing the `modules/assets` Terraform module

The module provisions a private S3 asset bucket and the IRSA role an EKS
service account uses to read it. The original (buggy) version is preserved
verbatim in commit `46e75ff`; each fix below landed in its own commit.

## Approach

1. Fix what blocks `terraform validate` / `plan` (Bugs 1–2).
2. Run `trivy config` on the now-valid module, then fix its findings plus
   anything found by manual review.
3. Re-run Trivy until it's clean.

**Why this order:** Trivy on the original code reports 9 findings. With only
the role reference fixed, it reports 10. The `s3:*` policy (`AWS-0345`) is
invisible until Trivy can link the policy to its role. Scanning code that
doesn't validate gives an incomplete result.

## Summary

| # | Bug | Category | Fix |
|---|-----|----------|-----|
| 1 | Reference to undeclared resource `aws_iam_role.reader` | `terraform plan` fails | Reference `aws_iam_role.assets_reader` |
| 2 | `data.aws_iam_policy_document.irsa` not declared in module scope | `terraform plan` fails | Author a trust policy scoped by `sub` + `aud` |
| 3 | `acl = "public-read"` on a bucket meant to be private | Security (Trivy AWS-0092 HIGH); also a latent apply failure | Remove ACL; `BucketOwnerEnforced` ownership controls |
| 4 | No S3 public access block | Security (Trivy AWS-0086/0087/0091/0093 HIGH, 0094 LOW) | `aws_s3_bucket_public_access_block`, all four flags `true` |
| 5 | Reader policy grants `s3:*` on `*` | Silent misconfiguration + security (Trivy AWS-0345 HIGH, masked by Bug 1) | `s3:ListBucket` on the bucket, `s3:GetObject` on `bucket/*` |

---

## Bug 1 — Reference to an undeclared resource (plan fails)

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

## Bug 2 — IRSA trust-policy data source not in module scope (plan fails)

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

## Bug 3 — Public-read ACL on a "private" bucket (security)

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

## Bug 4 — No public access block (security)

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

## Bug 5 — "Reader" role has `s3:*` on `*` (silent misconfiguration / security)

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
