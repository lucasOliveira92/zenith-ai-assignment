module "network" {
  source = "../../modules/network"

  name = "zenith-${var.environment}"
  cidr = var.vpc_cidr
  azs  = var.azs
}
