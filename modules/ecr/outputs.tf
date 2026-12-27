output "repository_urls" {
  description = "Repository URLs by name (registry/repository, used in image references)."
  value       = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "repository_arns" {
  description = "Repository ARNs by name (used in the CI push role's IAM policy)."
  value       = { for k, r in aws_ecr_repository.this : k => r.arn }
}
