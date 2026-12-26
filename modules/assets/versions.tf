terraform {
  required_version = ">= 1.9.0" # cross-variable validation (1.9+); terraform test mocks (1.7+)

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}
