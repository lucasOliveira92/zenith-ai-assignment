output "ecr_repository_urls" {
  description = "Image repository URLs, consumed by CI (push) and the env manifests (pull)."
  value       = module.ecr.repository_urls
}

output "ecr_repository_arns" {
  description = "Repository ARNs, for the CI push role's IAM policy."
  value       = module.ecr.repository_arns
}

output "ci_role_arn" {
  description = "GitHub Actions role for pushing images (Part 4 workflow)."
  value       = module.github_oidc.role_arn
}
