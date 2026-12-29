terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    # Exact pin: 5.25.0 added a plan-time API call to cloudflare_ruleset that
    # crashes without network access, so offline plans need 5.24.0.
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "5.24.0"
    }
  }
}
