# Subnet layout inside the /16 (x.x = the first two octets of var.cidr):
#   private /19 (8,192 addresses each): x.x.0.0, x.x.32.0, x.x.64.0
#   public  /24 (256 addresses each):   x.x.96.0, x.x.97.0, x.x.98.0
#   x.x.99.0 upward is left free.
# Private subnets are large because the VPC CNI gives every pod an address
# from the subnet. Reasons and sources: docs/part-2-infrastructure.md.
locals {
  private_subnets = [for i, _ in var.azs : cidrsubnet(var.cidr, 3, i)]
  public_subnets  = [for i, _ in var.azs : cidrsubnet(var.cidr, 8, 96 + i)]
}

# Trivy suppression (reason in docs/part-2-infrastructure.md):
# - AWS-0178: flow logs off. Not asked for by the brief, and the module's flow
#   logs make plan call STS GetCallerIdentity, which fails offline (observed:
#   403). With a real account: enable_flow_log plus a destination.
#trivy:ignore:AWS-0178
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.9"

  name = var.name
  cidr = var.cidr
  azs  = var.azs

  private_subnets = local.private_subnets
  public_subnets  = local.public_subnets

  # One NAT gateway per zone: if a zone fails, the others keep outbound access.
  enable_nat_gateway     = true
  single_nat_gateway     = false
  one_nat_gateway_per_az = true

  # Subnet discovery for the AWS Load Balancer Controller, and for Karpenter
  # (value = cluster name, which is var.name).
  public_subnet_tags = { "kubernetes.io/role/elb" = "1" }
  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = "1"
    "karpenter.sh/discovery"          = var.name
  }

  tags = var.tags
}
