variable "bucket_name" { type = string }
variable "env" { type = string }

variable "oidc_provider_arn" {
  description = "ARN of the EKS cluster's IAM OIDC provider used for IRSA."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:iam::[0-9]{12}:oidc-provider/.+$", var.oidc_provider_arn))
    error_message = "oidc_provider_arn must be an IAM OIDC provider ARN."
  }
}

variable "service_account_namespace" {
  description = "Kubernetes namespace of the service account allowed to assume the reader role."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", var.service_account_namespace))
    error_message = "service_account_namespace must be a valid Kubernetes namespace (DNS-1123 label)."
  }
}

variable "service_account_name" {
  description = "Kubernetes service account allowed to assume the reader role."
  type        = string

  validation {
    condition     = length(var.service_account_name) <= 253 && can(regex("^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$", var.service_account_name))
    error_message = "service_account_name must be a valid Kubernetes name (DNS-1123 subdomain)."
  }
}
