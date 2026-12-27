# Remote state in this environment's own account. Locking uses an S3 lock file
# (use_lockfile); DynamoDB-based locking is deprecated.
#
# Offline plans: scripts/plan-offline.sh generates a gitignored
# offline_override.tf that replaces this backend with a local one.
terraform {
  backend "s3" {
    bucket       = "zenith-staging-tfstate-111111111111"
    key          = "staging/terraform.tfstate"
    region       = "eu-west-1"
    use_lockfile = true
    encrypt      = true
  }
}
