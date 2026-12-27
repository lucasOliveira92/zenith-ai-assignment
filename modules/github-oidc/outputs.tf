output "role_arn" {
  description = "CI role ARN, used by aws-actions/configure-aws-credentials in the workflow."
  value       = aws_iam_role.ci.arn
}

output "oidc_provider_arn" {
  description = "ARN of the GitHub OIDC provider."
  value       = aws_iam_openid_connect_provider.github.arn
}
