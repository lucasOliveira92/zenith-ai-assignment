resource "aws_iam_role" "assets_reader" {
  name               = "${var.env}-assets-reader"
  description        = "IRSA role: read-only access to the ${var.bucket_name} assets bucket."
  assume_role_policy = data.aws_iam_policy_document.irsa.json
  tags               = var.tags
}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  # S3 bucket ARNs are deterministic (arn:<partition>:s3:::<name>). Deriving it
  # from the name instead of aws_s3_bucket.assets.arn lets the policies below
  # render at plan time (visible in plan output, testable with terraform test).
  bucket_arn = "arn:${data.aws_partition.current.partition}:s3:::${var.bucket_name}"
}

# Least privilege: read objects from *this* bucket only.
data "aws_iam_policy_document" "assets_read" {
  statement {
    sid       = "ListAssetsBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [local.bucket_arn]
  }

  statement {
    sid       = "ReadAssetObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${local.bucket_arn}/*"]
  }
}

# Separate document: the key ARN contains a random ID, so this one can only be
# read during apply.
data "aws_iam_policy_document" "assets_kms" {
  # Objects are SSE-KMS encrypted: GetObject needs kms:Decrypt on the key.
  # kms:ViaService limits use of the key to requests coming from S3.
  statement {
    sid       = "DecryptAssetObjectsViaS3"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.assets.arn]

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${data.aws_region.current.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "assets_read" {
  name   = "assets-read"
  role   = aws_iam_role.assets_reader.id
  policy = data.aws_iam_policy_document.assets_read.json
}

resource "aws_iam_role_policy" "assets_kms" {
  name   = "assets-kms-decrypt"
  role   = aws_iam_role.assets_reader.id
  policy = data.aws_iam_policy_document.assets_kms.json
}
