# Plan-only tests for modules/access-logs. No AWS account: placeholder
# credentials, every run uses `command = plan`. The bucket ARN is built from
# the name, so the delivery policy renders at plan time.
#
# Run: cd modules/access-logs && terraform init && terraform test

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "stub"
  secret_key                  = "stub"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  bucket_name         = "test-access-logs"
  account_id          = "111111111111"
  source_bucket_names = ["test-assets"]
}

run "delivery_policy_is_scoped" {
  command = plan

  assert {
    condition = jsondecode(data.aws_iam_policy_document.this.json).Statement == [{
      Sid       = "S3ServerAccessLogsPolicy"
      Effect    = "Allow"
      Action    = "s3:PutObject"
      Resource  = "arn:aws:s3:::test-access-logs/*"
      Principal = { Service = "logging.s3.amazonaws.com" }
      Condition = {
        ArnLike      = { "aws:SourceArn" = "arn:aws:s3:::test-assets" }
        StringEquals = { "aws:SourceAccount" = "111111111111" }
      }
    }]
    error_message = "Only the S3 logging service may write, only from the listed buckets in this account."
  }
}

run "aws_log_bucket_requirements" {
  command = plan

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "Log buckets must use SSE-S3: AWS doesn't support SSE-KMS for server access log delivery."
  }

  assert {
    condition     = one(aws_s3_bucket_ownership_controls.this.rule).object_ownership == "BucketOwnerEnforced"
    error_message = "ACLs must be disabled (delivery is granted by bucket policy)."
  }

  assert {
    condition     = one(aws_s3_bucket_versioning.this.versioning_configuration).status == "Enabled"
    error_message = "Versioning must be on (audit trail)."
  }
}

run "rejects_invalid_account" {
  command = plan
  variables {
    account_id = "123"
  }
  expect_failures = [var.account_id]
}

run "rejects_no_sources" {
  command = plan
  variables {
    source_bucket_names = []
  }
  expect_failures = [var.source_bucket_names]
}
