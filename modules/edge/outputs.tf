output "certificate_arn" {
  description = "ACM certificate for the ALB's HTTPS listener (Ingress certificate-arn). Available once issued."
  value       = aws_acm_certificate_validation.alb.certificate_arn
}

output "alb_security_group_id" {
  description = "Security group for the ALB (Ingress security-groups)."
  value       = aws_security_group.alb.id
}

output "checkout_hostname" {
  description = "Zenith's own checkout hostname."
  value       = local.checkout_hostname
}

output "customers_hostname" {
  description = "CNAME target merchants point their domain at."
  value       = local.customers_hostname
}

output "merchant_ownership_records" {
  description = "Per merchant hostname: the TXT record the merchant adds to prove ownership."
  value = {
    for h, ch in cloudflare_custom_hostname.merchant : h => ch.ownership_verification
  }
}
