# Plan-only tests for modules/github-oidc. No AWS account: placeholder
# credentials, every run uses `command = plan`. The provider ARN is built from
# account_id, so the trust policy renders at plan time without overrides.
#
# Trivy does not flag ECR wildcards (observed: `ecr:*` on `*` scanned clean),
# so these tests are the guard for the push policy.
#
# Run: cd modules/github-oidc && terraform init && terraform test

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "stub"
  secret_key                  = "stub"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  account_id          = "333333333333"
  github_repository   = "octo-org@123456/octo-repo@456789"
  allowed_refs        = ["refs/heads/main", "refs/tags/v*"]
  ecr_repository_arns = ["arn:aws:ecr:eu-west-1:333333333333:repository/checkout-api"]
}

run "trust_is_pinned_to_repo_and_refs" {
  command = plan

  assert {
    condition = (
      jsondecode(data.aws_iam_policy_document.trust.json).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:sub"]
      == ["repo:octo-org@123456/octo-repo@456789:ref:refs/heads/main", "repo:octo-org@123456/octo-repo@456789:ref:refs/tags/v*"]
    )
    error_message = "sub must allow only this repo's main branch and v* tags."
  }

  assert {
    condition = (
      jsondecode(data.aws_iam_policy_document.trust.json).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"]
      == "sts.amazonaws.com"
    )
    error_message = "aud must be sts.amazonaws.com (StringEquals)."
  }

  assert {
    condition     = jsondecode(data.aws_iam_policy_document.trust.json).Statement[0].Principal.Federated == "arn:aws:iam::333333333333:oidc-provider/token.actions.githubusercontent.com"
    error_message = "Trust principal must be this account's GitHub OIDC provider."
  }
}

run "push_policy_is_least_privilege" {
  command = plan

  # Only GetAuthorizationToken may use "*" (it has no resource type).
  assert {
    condition = alltrue([
      for st in jsondecode(data.aws_iam_policy_document.push.json).Statement :
      st.Sid == "EcrLogin" || !contains(flatten([st.Resource]), "*")
    ])
    error_message = "Only the EcrLogin statement may use Resource = \"*\"."
  }

  assert {
    condition = toset(flatten([
      for st in jsondecode(data.aws_iam_policy_document.push.json).Statement : st.Action
      ])) == toset([
      "ecr:GetAuthorizationToken",
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
    ])
    error_message = "Push policy must grant exactly login + the five push actions (no pull, no delete, no wildcards)."
  }
}

run "rejects_empty_refs" {
  command = plan
  variables {
    allowed_refs = []
  }
  expect_failures = [var.allowed_refs]
}

run "rejects_pull_request_subject" {
  command = plan
  variables {
    allowed_refs = ["pull_request"]
  }
  expect_failures = [var.allowed_refs]
}

run "rejects_invalid_repository" {
  command = plan
  variables {
    github_repository = "not-a-repo"
  }
  expect_failures = [var.github_repository]
}

# Repositories created after 2026-07-15 sign tokens with owner and repository
# IDs; a trust policy built from owner/name would never match.
run "rejects_mutable_repository_format" {
  command = plan
  variables {
    github_repository = "octo-org/octo-repo"
  }
  expect_failures = [var.github_repository]
}
