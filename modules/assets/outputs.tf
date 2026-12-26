output "bucket_name" {
  description = "Name of the assets bucket."
  value       = aws_s3_bucket.assets.id
}

output "bucket_arn" {
  description = "ARN of the assets bucket."
  value       = aws_s3_bucket.assets.arn
}

output "kms_key_arn" {
  description = "ARN of the KMS key encrypting the bucket (writers need kms:GenerateDataKey on it)."
  value       = aws_kms_key.assets.arn
}

output "reader_role_arn" {
  description = "IRSA role ARN; set as eks.amazonaws.com/role-arn on the service account."
  value       = aws_iam_role.assets_reader.arn
}

output "reader_role_name" {
  description = "Name of the IRSA reader role."
  value       = aws_iam_role.assets_reader.name
}
