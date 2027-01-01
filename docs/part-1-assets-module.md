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

### Bucket ARN built from the name

The policies build the bucket ARN as `arn:<partition>:s3:::<bucket_name>`
instead of referencing the bucket resource, so their JSON is known at plan
time: visible in the plan and checked by the plan-only tests. Overriding the
ARN in tests still left the JSON unknown, and a mock provider would test fake
values ([mocking](https://developer.hashicorp.com/terraform/language/tests/mocking)).
*Tradeoff:* the ARN is built by hand rather than read from AWS. The KMS policy
still shows as "read during apply", because the key ARN holds an ID AWS
generates.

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

`aws_iam_role_policy.assets_read` pointed at `aws_iam_role.reader.id`, but
the role is declared as `aws_iam_role.assets_reader`. `validate` fails with
`A managed resource "aws_iam_role" "reader" has not been declared`.

**Fix.** `role = aws_iam_role.assets_reader.id`. I fixed the reference rather
than renaming the resource: a resource's name is its address in state, so a
rename on an existing deployment would need a
[`moved {}` block](https://developer.hashicorp.com/terraform/language/moved)
to keep Terraform from destroying the role.

## #2 Assumption — IRSA trust-policy data source

`assume_role_policy` references `data.aws_iam_policy_document.irsa`, which
the brief says to assume "is defined elsewhere". But the brief also requires
`plan` output, and a module can only see its own data sources, so
"elsewhere" can only be another file of the same module: `irsa.tf`.

**What I defined.** A trust policy built from three new, validated inputs
(`oidc_provider_arn`, `service_account_namespace`, `service_account_name`),
matching the
[EKS IRSA guide](https://docs.aws.amazon.com/eks/latest/userguide/associate-service-account-role.html):

- `Federated` principal = the cluster's OIDC provider.
- `<issuer>:sub = system:serviceaccount:<ns>:<sa>`. Without it, a token from
  **any** service account in the cluster would match.
- `<issuer>:aud = sts.amazonaws.com`. Rejects tokens minted for other
  audiences.

# B. Trivy findings

## #3 — Public-read ACL on a "private" bucket

`acl = "public-read"` made every object world-readable, contradicting
"private asset bucket" (`AWS-0092`, HIGH). `validate` also warns that `acl`
is deprecated.

**Fix.** Removed the ACL. `aws_s3_bucket_ownership_controls` with
`BucketOwnerEnforced` disables ACLs, so access is governed only by IAM and
the bucket policy. That is already S3's default for new buckets
([Object Ownership](https://docs.aws.amazon.com/AmazonS3/latest/userguide/about-object-ownership.html));
stating it makes drift visible in `plan`.

## #4 — No public access block

Nothing at the bucket level stopped a future public ACL or bucket policy
from exposing the data (`AWS-0086`, `0087`, `0091`, `0093` HIGH, `0094` LOW).

**Fix.** `aws_s3_bucket_public_access_block` with all four flags `true`, as
AWS recommends
([Block Public Access](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html)).
The account-level block is outside this module's scope.

## #5 — "Reader" role has `s3:*` on `*`

The silent misconfiguration: it passes `validate` and `plan` with no warning.
Through IRSA, a compromised pod would get write and delete access to every
bucket in the account, and could undo #3 and #4. Trivy `AWS-0345` (HIGH)
only sees it once #1 is fixed.

**Fix.** `s3:ListBucket` on the bucket and `s3:GetObject` on `bucket/*`
([S3 policy actions](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-with-s3-policy-actions.html)),
plus `kms:Decrypt` on this bucket's key only (#6). `ListBucket` is included
so a missing object returns 404, not 403
([GetObject](https://docs.aws.amazon.com/AmazonS3/latest/API/API_GetObject.html)).

## #6 — No customer-managed encryption key

S3 encrypts with SSE-S3 by default; Trivy `AWS-0132` (HIGH) asks for a
customer-managed key.

**Fix.** A dedicated `aws_kms_key` with rotation and an alias, as the
bucket's default SSE-KMS key with `bucket_key_enabled = true` (Bucket Keys
can reduce KMS request costs by up to 99%,
[S3 Bucket Keys](https://docs.aws.amazon.com/AmazonS3/latest/userguide/bucket-key.html)).
The reader gets `kms:Decrypt` on this key only, and only through S3
(`kms:ViaService`,
[conditions](https://docs.aws.amazon.com/kms/latest/developerguide/conditions-kms.html#conditions-kms-via-service)).

*Tradeoff:* for an assets bucket, SSE-S3 would be enough: no key to manage,
no KMS permissions, no KMS cost. I chose a customer-managed key deliberately
for this exercise, to work through the full setup. The cost: KMS charges
([AWS KMS pricing](https://aws.amazon.com/kms/pricing/)), every reader needs
`kms:Decrypt` and every writer `kms:GenerateDataKey`, and deleting the key
makes all objects unreadable, hence the 30-day deletion window. Keeping
SSE-S3 and suppressing `AWS-0132` with a written reason would also have been
valid.

## #7 — No versioning

An accidental overwrite or a bad asset deploy was unrecoverable (`AWS-0090`,
MEDIUM).

**Fix.** Versioning, plus a lifecycle rule that expires noncurrent versions
after `noncurrent_version_retention_days` (default 30) and aborts incomplete
multipart uploads after 7 days, so versioning can't silently grow the bill.

## #8 — No access logging

No audit trail of who read what (`AWS-0089`, LOW).

**Fix.** `aws_s3_bucket_logging` to `access_log_bucket`, a log bucket owned
by the environment. Making it a required input is my design choice: an asset
bucket in a multi-tenant platform shouldn't be able to opt out of an audit
trail. The input must be a valid bucket name, different from `bucket_name`.

# C. Additional hardening (manual review)

## #9 — Plain HTTP allowed

The platform baseline is "HTTPS everywhere", and nothing stopped `http://`
requests.

**Fix.** A bucket policy that denies `s3:*` when `aws:SecureTransport =
false` (AWS's
["HTTPS only" example](https://docs.aws.amazon.com/AmazonS3/latest/userguide/example-bucket-policies.html#example-bucket-policies-HTTP-HTTPS),
Security Hub
[S3.5](https://docs.aws.amazon.com/securityhub/latest/userguide/s3-controls.html#s3-5))
or `s3:TlsVersion < 1.2`
([minimum TLS example](https://docs.aws.amazon.com/AmazonS3/latest/userguide/amazon-s3-policy-keys.html#example-object-tls-version)).
It applies after the public access block (`depends_on`).

*Tradeoff:* a deny on every principal includes administrators, so a wrong
condition locks everyone out, Terraform included. The recovery is the
account root user deleting the policy
([S3 403 troubleshooting](https://docs.aws.amazon.com/AmazonS3/latest/userguide/troubleshoot-403-errors.html)).

## #10 — No provider version constraints

With no `terraform {}` block, `init` would accept any future AWS provider
major version and its breaking changes.

**Fix.** `versions.tf`: Terraform `>= 1.9.0`, needed for validations that
reference another variable (`access_log_bucket` vs `bucket_name`,
[changelog](https://github.com/hashicorp/terraform/blob/v1.9/CHANGELOG.md)),
and `hashicorp/aws ~> 6.0`, needed for `data.aws_region.region`. Lock files
are committed in the *root* modules (`envs/*`, `examples/*`), not in this
reusable module.

## #11 — Module interface: no outputs, no input validation, no tags

Without outputs, a caller can't get the role ARN the ServiceAccount
annotation needs. Bad input only failed at apply, and nothing was tagged.

**Fix.**
- `outputs.tf`: `bucket_name`, `bucket_arn`, `kms_key_arn`,
  `reader_role_arn`, `reader_role_name`.
- Every input has a `description` and a validation. Bucket names follow the
  [S3 naming rules](https://docs.aws.amazon.com/AmazonS3/latest/userguide/bucketnamingrules.html),
  plus one extra restriction: no periods, because AWS notes they prevent
  virtual-host-style addressing over HTTPS, which conflicts with #9. `env`
  is a short slug (it becomes part of an IAM role name, max 64 characters,
  [IAM quotas](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_iam-quotas.html)).
- A `tags` input on the bucket, key and role, merged with the provider's
  `default_tags` that the environments set (Part 2).
