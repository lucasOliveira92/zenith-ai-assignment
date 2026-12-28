output "cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint (private)."
  value       = module.eks.cluster_endpoint
}

output "oidc_provider_arn" {
  description = "Cluster OIDC provider ARN, for IRSA roles (assets reader, Load Balancer Controller)."
  value       = module.eks.oidc_provider_arn
}

output "karpenter_queue_name" {
  description = "Interruption queue name, for the Karpenter Helm values."
  value       = module.karpenter.queue_name
}

output "karpenter_node_role_name" {
  description = "Node IAM role name, for the Karpenter EC2NodeClass."
  value       = module.karpenter.node_iam_role_name
}
