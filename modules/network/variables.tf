variable "name" {
  description = "Name prefix for the VPC and its resources (e.g. zenith-staging). Must equal the EKS cluster name: it is the Karpenter discovery tag value."
  type        = string
}

variable "cidr" {
  description = "VPC address range. Must be a /16: the subnet layout in main.tf is calculated for that size."
  type        = string

  validation {
    condition     = can(cidrhost(var.cidr, 0)) && endswith(var.cidr, "/16") && try(cidrhost(var.cidr, 0) == split("/", var.cidr)[0], false)
    error_message = "cidr must be a valid IPv4 /16 network address, e.g. 10.10.0.0/16."
  }
}

variable "azs" {
  description = "Availability zone names. Passed in rather than looked up so plan does not need an AWS call."
  type        = list(string)
  default     = ["eu-west-1a", "eu-west-1b", "eu-west-1c"]

  validation {
    condition     = length(var.azs) >= 2 && length(var.azs) <= 3
    error_message = "azs must list 2 or 3 zones (the subnet layout reserves space for 3)."
  }
}

variable "tags" {
  description = "Tags applied to taggable resources (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
