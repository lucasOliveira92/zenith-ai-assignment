resource "aws_iam_role" "assets_reader" {
  name               = "${var.env}-assets-reader"
  description        = "IRSA role: read-only access to the ${var.bucket_name} assets bucket."
  assume_role_policy = data.aws_iam_policy_document.irsa.json
  tags               = var.tags
}

# Least privilege: read objects from *this* bucket only.
data "aws_iam_policy_document" "assets_read" {
  statement {
    sid       = "ListAssetsBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.assets.arn]
  }

  statement {
    sid       = "ReadAssetObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.assets.arn}/*"]
  }

  # Objects are SSE-KMS encrypted: GetObject needs kms:Decrypt on the key.
  # kms:ViaService restricts use of the key to requests made through S3,
  # so the credentials can't be used to decrypt arbitrary ciphertext.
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

data "aws_region" "current" {}

resource "aws_iam_role_policy" "assets_read" {
  name   = "assets-read"
  role   = aws_iam_role.assets_reader.id
  policy = data.aws_iam_policy_document.assets_read.json
}
