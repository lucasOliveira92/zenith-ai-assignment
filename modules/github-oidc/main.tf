data "aws_partition" "current" {}

locals {
  # IAM OIDC provider ARNs are deterministic
  # (arn:<partition>:iam::<account>:oidc-provider/<host>). Building it instead
  # of reading aws_iam_openid_connect_provider.github.arn lets the trust policy
  # render at plan time (visible in plan output, testable with terraform test).
  oidc_provider_arn = "arn:${data.aws_partition.current.partition}:iam::${var.account_id}:oidc-provider/token.actions.githubusercontent.com"
}

# One provider per URL per account (IAM requires a unique URL), in the same
# account as the role that trusts it. No thumbprint: IAM verifies GitHub's
# certificate against its trusted root CAs.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}

data "aws_iam_policy_document" "trust" {
  statement {
    sid     = "GitHubActionsOIDC"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # sub identifies the workflow run: repo:<owner>/<repo>:ref:<ref>. Without
    # it, any GitHub repository could assume this role. StringLike only for
    # the tag wildcard. pull_request runs (sub ...:pull_request) never match.
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [for r in var.allowed_refs : "repo:${var.github_repository}:ref:${r}"]
    }
  }
}

resource "aws_iam_role" "ci" {
  name               = var.role_name
  description        = "GitHub Actions (${var.github_repository}): push images to ECR."
  assume_role_policy = data.aws_iam_policy_document.trust.json
  tags               = var.tags

  # The trust policy uses a built ARN, so make the provider exist first.
  depends_on = [aws_iam_openid_connect_provider.github]
}

data "aws_iam_policy_document" "push" {
  # ecr:GetAuthorizationToken has no resource type in the IAM reference, so it
  # can't be scoped to a repository.
  statement {
    sid       = "EcrLogin"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  # Push actions from AWS's repository policy push example; no pull, no delete.
  statement {
    sid    = "EcrPush"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
    ]
    resources = var.ecr_repository_arns
  }
}

resource "aws_iam_role_policy" "push" {
  name   = "ecr-push"
  role   = aws_iam_role.ci.id
  policy = data.aws_iam_policy_document.push.json
}
