variable "environment" {
  description = "Environment name, used in resource names and tags."
  type        = string
}

variable "account_id" {
  description = "AWS account ID this environment is deployed to."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-1"
}

variable "vpc_cidr" {
  description = "VPC address range (/16). Staging and prod use distinct ranges so they can be connected later."
  type        = string
}

variable "azs" {
  description = "Availability zones for the VPC; must belong to var.region."
  type        = list(string)
  default     = ["eu-west-1a", "eu-west-1b", "eu-west-1c"]
}

variable "node_instance_types" {
  description = "System node group instance types (Graviton)."
  type        = list(string)
}

variable "node_min_size" {
  description = "System node group minimum size."
  type        = number
}

variable "node_max_size" {
  description = "System node group maximum size."
  type        = number
}

variable "node_desired_size" {
  description = "System node group desired size."
  type        = number
}

variable "eks_admin_role_arns" {
  description = "IAM roles granted EKS cluster admin."
  type        = list(string)
}

variable "postgres" {
  description = "Postgres connection details (STUB: no database is provisioned). The app uses IAM database authentication, so there is no password."
  type = object({
    host     = string
    port     = number
    database = string
    username = string
  })
}

variable "cloudflare_zone_id" {
  description = "Cloudflare zone ID of this environment's zone."
  type        = string
}

variable "zone_name" {
  description = "Cloudflare zone name, e.g. prod.zenith.example."
  type        = string
}

variable "alb_dns_name" {
  description = "AWS hostname of the ALB created by the Load Balancer Controller for the Ingress. Set after the first ingress deploy."
  type        = string
}

variable "merchant_hostnames" {
  description = "Merchant domains served through Cloudflare for SaaS custom hostnames."
  type        = list(string)
  default     = []
}

variable "waf_enabled" {
  description = "Deploy the Cloudflare WAF managed rulesets on the zone."
  type        = bool
}

variable "daily_budget_usd" {
  description = "Daily AWS spend, in USD, above which the budget alert is emailed."
  type        = number
}

variable "budget_alert_emails" {
  description = "Addresses that receive the daily budget alert."
  type        = list(string)
}
