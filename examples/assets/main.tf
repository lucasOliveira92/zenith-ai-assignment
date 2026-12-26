# Plan harness for modules/assets.
#
# STUBBED: no AWS account is used. The provider runs with placeholder
# credentials and skips every API call `plan` would otherwise make, so
# `terraform plan` works offline. Every value below (account ID, OIDC
# provider, log bucket) is a placeholder; `apply` would fail by design.
# See README.md in this folder.

terraform {
  required_version = ">= 1.7.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "eu-west-1"

  # --- Offline stubs (plan-only) ---
  access_key                  = "AKIAEXAMPLESTUB00000"
  secret_key                  = "stub-secret-not-real"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true

  default_tags {
    tags = {
      Project   = "zenith"
      ManagedBy = "terraform"
      Env       = "example"
    }
  }
}

module "assets" {
  source = "../../modules/assets"

  env         = "staging"
  bucket_name = "zenith-staging-assets-example"

  # Placeholder EKS OIDC provider (account 111111111111 is not real).
  oidc_provider_arn         = "arn:aws:iam::111111111111:oidc-provider/oidc.eks.eu-west-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B71EXAMPLE"
  service_account_namespace = "checkout"
  service_account_name      = "checkout-api"

  # Assumed to exist; in envs/* it is created by the environment.
  access_log_bucket = "zenith-staging-access-logs-example"

  tags = {
    Component = "assets"
  }
}

output "reader_role_arn" {
  value = module.assets.reader_role_arn
}

output "bucket_name" {
  value = module.assets.bucket_name
}
