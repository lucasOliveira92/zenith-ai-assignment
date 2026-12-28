output "aws_lb_controller_role_arn" {
  description = "AWS Load Balancer Controller role ARN."
  value       = module.aws_lb_controller.iam_role_arn
}

output "external_secrets_role_arn" {
  description = "External Secrets Operator role ARN."
  value       = module.external_secrets.iam_role_arn
}
