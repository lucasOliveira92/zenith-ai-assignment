# Values the Ingress needs (gitops/apps/checkout-api/overlays/staging/kustomization.yaml).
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

# Value the Karpenter EC2NodeClass needs (gitops/platform/<env>/karpenter.yaml).
output "karpenter_node_role_name" {
  description = "IAM role for Karpenter-launched nodes (name has a random suffix)."
  value       = module.eks.karpenter_node_role_name
}
