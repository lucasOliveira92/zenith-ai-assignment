# Values the Ingress manifest needs (k8s/checkout-api/ingress.yaml).
output "certificate_arn" {
  description = "ACM certificate for the ALB's HTTPS listener."
  value       = module.edge.certificate_arn
}

output "alb_security_group_id" {
  description = "Security group for the ALB (HTTPS from Cloudflare only)."
  value       = module.edge.alb_security_group_id
}

output "merchant_ownership_records" {
  description = "Per merchant hostname: the TXT record the merchant adds to prove ownership."
  value       = module.edge.merchant_ownership_records
}
