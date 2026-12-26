resource "aws_s3_bucket" "assets" {
  bucket = var.bucket_name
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
