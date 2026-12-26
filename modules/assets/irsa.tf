# IRSA trust policy for the assets reader role.
#
# The brief says this data source is "defined elsewhere". Terraform resolves
# names per *module*, not per file, so it must live inside this module for
# plan to succeed. It is kept in its own file to honour that separation.
#
# The trust is pinned to exactly one Kubernetes service account (`sub`) and to
# the STS audience (`aud`). Without the `sub` condition, only the OIDC provider
# and audience would be checked, so a token from any service account in the
# cluster would match.

locals {
  # arn:aws:iam::<acct>:oidc-provider/oidc.eks.<region>.amazonaws.com/id/<ID>
  #   -> oidc.eks.<region>.amazonaws.com/id/<ID>
  oidc_issuer = element(split("oidc-provider/", var.oidc_provider_arn), 1)
}

data "aws_iam_policy_document" "irsa" {
  statement {
    sid     = "EksServiceAccountAssumeRole"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:sub"
      values   = ["system:serviceaccount:${var.service_account_namespace}:${var.service_account_name}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}
