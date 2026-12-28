output "bucket_name" {
  description = "Log bucket name (pass to modules/assets access_log_bucket)."
  value       = aws_s3_bucket.this.id
}

output "bucket_arn" {
  description = "Log bucket ARN."
  value       = aws_s3_bucket.this.arn
}
