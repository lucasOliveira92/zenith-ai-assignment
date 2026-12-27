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
