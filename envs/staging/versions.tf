terraform {
  required_version = ">= 1.11.0" # S3 native state locking (use_lockfile) is GA from 1.11.0
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    # Exact pin, same as modules/edge (5.25.0+ breaks offline plans).
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "5.24.0"
    }
  }
}
