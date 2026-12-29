# Offline plans: scripts/plan-offline.sh generates a gitignored
# offline_override.tf with placeholder credentials for this provider.
provider "aws" {
  region = var.region

  # Refuse to run against any other account (e.g. staging code with prod
  # credentials).
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = {
      Project     = "zenith-checkout"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

# Token from the CLOUDFLARE_API_TOKEN environment variable, never in tfvars.
# Plan needs no token (provider 5.24.0 makes no API calls during plan).
provider "cloudflare" {}
