# Plan-only regression tests for modules/assets. No AWS account is used:
# the provider runs with placeholder credentials and every run uses
# `command = plan`.
#
# The module derives the bucket ARN from var.bucket_name, so the S3 read policy
# and the bucket policy render at plan time without overrides.
#
# Run: cd modules/assets && terraform init && terraform test

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "stub"
  secret_key                  = "stub"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  env                       = "staging"
  bucket_name               = "zenith-test-assets"
  access_log_bucket         = "zenith-test-access-logs"
  oidc_provider_arn         = "arn:aws:iam::111111111111:oidc-provider/oidc.eks.eu-west-1.amazonaws.com/id/EXAMPLE"
  service_account_namespace = "checkout"
  service_account_name      = "checkout-api"
}

# --- Bugs 3-4: bucket is private ----------------------------------------------

run "bucket_is_private" {
  command = plan

  assert {
    condition     = aws_s3_bucket_ownership_controls.assets.rule[0].object_ownership == "BucketOwnerEnforced"
    error_message = "ACLs must be disabled (BucketOwnerEnforced)."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.assets.block_public_acls,
      aws_s3_bucket_public_access_block.assets.block_public_policy,
      aws_s3_bucket_public_access_block.assets.ignore_public_acls,
      aws_s3_bucket_public_access_block.assets.restrict_public_buckets,
    ])
    error_message = "All four public access block flags must be true."
  }
}

# --- Bug 5: reader policy is read-only and scoped -----------------------------

run "reader_policy_is_least_privilege" {
  command = plan

  assert {
    condition = toset(flatten([
      for st in jsondecode(data.aws_iam_policy_document.assets_read.json).Statement : st.Action
    ])) == toset(["s3:ListBucket", "s3:GetObject"])
    error_message = "S3 read policy must grant exactly s3:ListBucket and s3:GetObject."
  }

  assert {
    condition = alltrue(flatten([
      for st in jsondecode(data.aws_iam_policy_document.assets_read.json).Statement : [
        for r in flatten([st.Resource]) : r != "*"
      ]
    ]))
    error_message = "Reader policy must not use Resource = \"*\"."
  }
}

# --- Bug 2: IRSA trust is pinned to one service account -----------------------

run "irsa_trust_is_scoped" {
  command = plan

  assert {
    condition = (
      jsondecode(data.aws_iam_policy_document.irsa.json).Statement[0].Condition.StringEquals["oidc.eks.eu-west-1.amazonaws.com/id/EXAMPLE:sub"]
      == "system:serviceaccount:checkout:checkout-api"
    )
    error_message = "Trust policy must pin sub to the configured service account."
  }

  assert {
    condition = (
      jsondecode(data.aws_iam_policy_document.irsa.json).Statement[0].Condition.StringEquals["oidc.eks.eu-west-1.amazonaws.com/id/EXAMPLE:aud"]
      == "sts.amazonaws.com"
    )
    error_message = "Trust policy must pin aud to sts.amazonaws.com."
  }
}

# --- Bugs 6, 9: encryption and TLS --------------------------------------------

run "encrypted_with_kms" {
  command = plan

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.assets.rule).apply_server_side_encryption_by_default[0].sse_algorithm == "aws:kms"
    error_message = "Default encryption must be SSE-KMS."
  }

  assert {
    condition     = aws_kms_key.assets.enable_key_rotation
    error_message = "KMS key rotation must be enabled."
  }
}

run "tls_enforced" {
  command = plan

  assert {
    condition = toset([
      for st in jsondecode(data.aws_iam_policy_document.assets_bucket.json).Statement : st.Sid if st.Effect == "Deny"
    ]) == toset(["DenyInsecureTransport", "DenyOutdatedTls"])
    error_message = "Bucket policy must deny insecure transport and TLS < 1.2."
  }
}

# --- Input validation ---------------------------------------------------------

run "rejects_dotted_bucket_name" {
  command = plan
  variables {
    bucket_name = "zenith.test.assets"
  }
  expect_failures = [var.bucket_name]
}

run "rejects_reserved_bucket_suffix" {
  command = plan
  variables {
    bucket_name = "zenith-test-s3alias"
  }
  expect_failures = [var.bucket_name]
}

run "rejects_log_bucket_equal_to_bucket" {
  command = plan
  variables {
    access_log_bucket = "zenith-test-assets"
  }
  expect_failures = [var.access_log_bucket]
}

run "rejects_invalid_namespace" {
  command = plan
  variables {
    service_account_namespace = "Checkout"
  }
  expect_failures = [var.service_account_namespace]
}
