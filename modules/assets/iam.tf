resource "aws_iam_role" "assets_reader" {
  name               = "${var.env}-assets-reader"
  description        = "IRSA role: read-only access to the ${var.bucket_name} assets bucket."
  assume_role_policy = data.aws_iam_policy_document.irsa.json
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
}

resource "aws_iam_role_policy" "assets_read" {
  name   = "assets-read"
  role   = aws_iam_role.assets_reader.id
  policy = data.aws_iam_policy_document.assets_read.json
}
