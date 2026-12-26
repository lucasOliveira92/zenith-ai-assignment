resource "aws_s3_bucket" "assets" {
  bucket = var.bucket_name
  tags   = var.tags
}

# Disable ACLs entirely: access is governed only by IAM + bucket policy.
# This is the AWS default for new buckets since April 2023, but stating it
# explicitly guards against drift and documents intent.
resource "aws_s3_bucket_ownership_controls" "assets" {
  bucket = aws_s3_bucket.assets.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Belt-and-braces: even if someone later attaches a public ACL or policy,
# S3 refuses/ignores it.
resource "aws_s3_bucket_public_access_block" "assets" {
  bucket = aws_s3_bucket.assets.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# --- Encryption at rest: customer-managed KMS key -------------------------

resource "aws_kms_key" "assets" {
  description             = "SSE-KMS key for the ${var.bucket_name} assets bucket"
  enable_key_rotation     = true
  deletion_window_in_days = var.kms_deletion_window_in_days
  tags                    = var.tags
}

resource "aws_kms_alias" "assets" {
  name          = "alias/${var.bucket_name}"
  target_key_id = aws_kms_key.assets.key_id
}

resource "aws_s3_bucket_server_side_encryption_configuration" "assets" {
  bucket = aws_s3_bucket.assets.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.assets.arn
    }
    # S3 Bucket Keys cut KMS request volume (and cost) by ~99% for
    # read-heavy workloads like static assets.
    bucket_key_enabled = true
  }
}

# --- Versioning + lifecycle ------------------------------------------------

resource "aws_s3_bucket_versioning" "assets" {
  bucket = aws_s3_bucket.assets.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Versioning gives recovery from bad deploys/deletes; the lifecycle rule
# stops old versions from accumulating cost forever.
resource "aws_s3_bucket_lifecycle_configuration" "assets" {
  bucket = aws_s3_bucket.assets.id

  rule {
    id     = "expire-noncurrent-and-abort-mpu"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  # Provider docs: versioning must be enabled before the lifecycle configuration.
  depends_on = [aws_s3_bucket_versioning.assets]
}

# --- Access logging (target bucket is owned by the environment) ------------

resource "aws_s3_bucket_logging" "assets" {
  bucket        = aws_s3_bucket.assets.id
  target_bucket = var.access_log_bucket
  target_prefix = "s3/${var.bucket_name}/"
}

# --- Bucket policy: TLS only ----------------------------------------------

data "aws_iam_policy_document" "assets_bucket" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.assets.arn,
      "${aws_s3_bucket.assets.arn}/*",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  # Require TLS 1.2 or later (AWS example: "Requiring a minimum TLS version").
  statement {
    sid     = "DenyOutdatedTls"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.assets.arn,
      "${aws_s3_bucket.assets.arn}/*",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "NumericLessThan"
      variable = "s3:TlsVersion"
      values   = ["1.2"]
    }
  }
}

resource "aws_s3_bucket_policy" "assets" {
  bucket = aws_s3_bucket.assets.id
  policy = data.aws_iam_policy_document.assets_bucket.json

  # Applying a policy before BPA is in place can race; order explicitly.
  depends_on = [aws_s3_bucket_public_access_block.assets]
}
