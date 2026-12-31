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

data "aws_partition" "current" {}

locals {
  name_prefix        = "zenith-${var.environment}"
  assets_bucket_name = "${local.name_prefix}-assets-${var.account_id}"
}

# Destination for the assets bucket's S3 server access logs.
module "access_logs" {
  source = "../../modules/access-logs"

  bucket_name         = "${local.name_prefix}-access-logs-${var.account_id}"
  account_id          = var.account_id
  source_bucket_names = [local.assets_bucket_name]
}

# Part 1 module: assets bucket + the app's runtime (IRSA) role.
module "assets" {
  source = "../../modules/assets"

  env                       = var.environment
  bucket_name               = local.assets_bucket_name
  oidc_provider_arn         = module.eks.oidc_provider_arn
  service_account_namespace = "checkout"
  service_account_name      = "checkout-api"
  access_log_bucket         = module.access_logs.bucket_name
}

# Controller roles (Pod Identity): Load Balancer Controller, External Secrets.
module "platform_roles" {
  source = "../../modules/platform-roles"

  cluster_name = module.eks.cluster_name
  secrets_manager_arns = [
    "arn:${data.aws_partition.current.partition}:secretsmanager:${var.region}:${var.account_id}:secret:${local.name_prefix}/*",
  ]
}

# App database connection details, synced into the cluster by External
# Secrets. Terraform owns the container; the real value is set outside
# Terraform and not overwritten (ignore_changes).
#
# Trivy suppression (reason in docs/part-2-infrastructure.md):
# - AWS-0098: AWS managed key on purpose, same reasoning as ECR; the value
#   isn't secret (IAM auth) and External Secrets needs no KMS grant.
#trivy:ignore:AWS-0098
resource "aws_secretsmanager_secret" "database" {
  name        = "${local.name_prefix}/checkout-api/database"
  description = "checkout-api Postgres connection details (IAM auth: no password)."
}

resource "aws_secretsmanager_secret_version" "database" {
  secret_id = aws_secretsmanager_secret.database.id
  secret_string = jsonencode({
    host     = var.postgres.host
    port     = var.postgres.port
    database = var.postgres.database
    username = var.postgres.username
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}

# Cloudflare in front of the ALB, plus the ALB's certificate and security
# group (referenced by the Ingress).
module "edge" {
  source = "../../modules/edge"

  zone_id            = var.cloudflare_zone_id
  zone_name          = var.zone_name
  alb_dns_name       = var.alb_dns_name
  merchant_hostnames = var.merchant_hostnames
  waf_enabled        = var.waf_enabled
  vpc_id             = module.network.vpc_id
  vpc_cidr           = var.vpc_cidr
}

# Daily cost guardrail for this account; why and limits in COST_NOTES.md.
module "budget" {
  source = "../../modules/budget"

  name            = "${local.name_prefix}-daily"
  account_id      = var.account_id
  daily_limit_usd = var.daily_budget_usd
  alert_emails    = var.budget_alert_emails
}
