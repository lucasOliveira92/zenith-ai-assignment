output "vpc_id" {
  description = "VPC ID."
  value       = module.vpc.vpc_id
}

output "private_subnet_ids" {
  description = "Private subnet IDs (nodes, pods, internal load balancers)."
  value       = module.vpc.private_subnets
}

output "public_subnet_ids" {
  description = "Public subnet IDs (internet-facing load balancers, NAT gateways)."
  value       = module.vpc.public_subnets
}

output "private_subnet_cidrs" {
  description = "Private subnet ranges."
  value       = local.private_subnets
}

output "public_subnet_cidrs" {
  description = "Public subnet ranges."
  value       = local.public_subnets
}
