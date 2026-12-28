variable "cluster_name" {
  description = "EKS cluster the Pod Identity associations belong to."
  type        = string
}

variable "secrets_manager_arns" {
  description = "Secrets External Secrets Operator may read (ARN patterns, e.g. arn:aws:secretsmanager:<region>:<acct>:secret:zenith/<env>/*)."
  type        = list(string)

  validation {
    condition     = length(var.secrets_manager_arns) > 0 && alltrue([for a in var.secrets_manager_arns : can(regex("^arn:aws[a-z-]*:secretsmanager:[a-z0-9-]+:[0-9]{12}:secret:.+$", a))])
    error_message = "secrets_manager_arns must be a non-empty list of Secrets Manager ARNs."
  }
}

variable "tags" {
  description = "Tags applied to taggable resources (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
