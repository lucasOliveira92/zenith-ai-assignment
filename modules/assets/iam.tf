resource "aws_iam_role" "assets_reader" {
  name               = "${var.env}-assets-reader"
  assume_role_policy = data.aws_iam_policy_document.irsa.json
}

resource "aws_iam_role_policy" "assets_read" {
  role = aws_iam_role.assets_reader.id
  policy = jsonencode({
    Version   = "2012-10-17",
    Statement = [{ Effect = "Allow", Action = "s3:*", Resource = "*" }]
  })
}
