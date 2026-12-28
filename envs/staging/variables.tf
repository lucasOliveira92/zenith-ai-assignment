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
