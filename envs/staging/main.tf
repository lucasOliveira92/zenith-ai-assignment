module "network" {
  source = "../../modules/network"

  name = "zenith-${var.environment}"
  cidr = var.vpc_cidr
  azs  = var.azs
}

module "eks" {
  source = "../../modules/eks"

  name           = "zenith-${var.environment}"
  vpc_id         = module.network.vpc_id
  subnet_ids     = module.network.private_subnet_ids
  instance_types = var.node_instance_types
  min_size       = var.node_min_size
  max_size       = var.node_max_size
  desired_size   = var.node_desired_size

  admin_role_arns = var.eks_admin_role_arns
}
