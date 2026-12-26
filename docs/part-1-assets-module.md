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
