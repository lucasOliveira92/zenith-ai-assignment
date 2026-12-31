data "aws_partition" "current" {}

module "ecr" {
  source = "../../modules/ecr"

  repository_names  = var.ecr_repository_names
  pull_account_ids  = var.ecr_pull_account_ids
  max_tagged_images = 500 # rollback window vs storage cost: see COST_NOTES.md
}

# Registry-level scan settings (AWS recommends configuring scanning at the
# registry rather than per repository). Basic scanning covers OS packages;
# CI's Trivy step is the release gate and also covers application packages.
resource "aws_ecr_registry_scanning_configuration" "this" {
  scan_type = "BASIC"

  rule {
    scan_frequency = "SCAN_ON_PUSH"
    repository_filter {
      filter      = "*"
      filter_type = "WILDCARD"
    }
  }
}

module "github_oidc" {
  source = "../../modules/github-oidc"

  account_id          = var.account_id
  github_repository   = var.github_repository
  allowed_refs        = var.ci_allowed_refs
  ecr_repository_arns = [for n in sort(tolist(var.ecr_repository_names)) : "arn:${data.aws_partition.current.partition}:ecr:${var.region}:${var.account_id}:repository/${n}"]
}

# Daily cost guardrail for this account; why and limits in COST_NOTES.md.
module "budget" {
  source = "../../modules/budget"

  name            = "zenith-shared-daily"
  account_id      = var.account_id
  daily_limit_usd = var.daily_budget_usd
  alert_emails    = var.budget_alert_emails
}
