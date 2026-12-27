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
