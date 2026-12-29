variable "zone_id" {
  description = "Cloudflare zone ID of this environment's zone."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.zone_id))
    error_message = "zone_id must be a 32-character Cloudflare zone ID."
  }
}

variable "zone_name" {
  description = "Cloudflare zone name, e.g. prod.zenith.example."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9-]+\\.)+[a-z]+$", var.zone_name))
    error_message = "zone_name must be a lowercase DNS name without a trailing dot."
  }
}

variable "alb_dns_name" {
  description = "AWS hostname of the ALB the Load Balancer Controller creates for the Ingress. Known only after the first deploy."
  type        = string

  validation {
    condition     = endswith(var.alb_dns_name, ".elb.amazonaws.com")
    error_message = "alb_dns_name must be an ALB hostname ending in .elb.amazonaws.com."
  }
}

variable "merchant_hostnames" {
  description = "Merchant domains served through Cloudflare for SaaS custom hostnames."
  type        = list(string)
  default     = []
}

variable "waf_enabled" {
  description = "Deploy the WAF managed rulesets (Cloudflare Managed, OWASP Core) on the zone."
  type        = bool
}

variable "vpc_id" {
  description = "VPC of the ALB."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC range: the ALB only sends traffic to targets inside it."
  type        = string
}

variable "target_port" {
  description = "Port the app's pods listen on (ALB target type ip)."
  type        = number
  default     = 8080
}

variable "tags" {
  description = "Tags applied to AWS resources (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
