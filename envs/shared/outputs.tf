output "ecr_repository_urls" {
  description = "Image repository URLs, consumed by CI (push) and the env manifests (pull)."
  value       = module.ecr.repository_urls
}

output "ecr_repository_arns" {
  description = "Repository ARNs, for the CI push role's IAM policy."
  value       = module.ecr.repository_arns
}
