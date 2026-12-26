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
