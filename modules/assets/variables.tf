variable "bucket_name" {
  description = "Globally unique name of the assets bucket."
  type        = string

  validation {
    # S3 general purpose bucket naming rules. Periods are excluded on purpose:
    # AWS notes they break virtual-host-style addressing over HTTPS.
    condition = (
      can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.bucket_name))
      && !anytrue([for p in ["xn--", "sthree-", "amzn-s3-demo-"] : startswith(var.bucket_name, p)])
      && !anytrue([for x in ["-s3alias", "--ol-s3", "--x-s3", "--table-s3", "-an"] : endswith(var.bucket_name, x)])
    )
    error_message = "bucket_name must be a valid S3 bucket name: 3-63 chars of lowercase letters, digits and '-' (no periods), without reserved prefixes or suffixes."
  }
}

variable "env" {
  description = "Environment name; prefixes the IAM role name."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,15}$", var.env))
    error_message = "env must be 2-16 chars of lowercase letters, digits and '-' (it becomes part of an IAM role name)."
  }
}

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

variable "kms_deletion_window_in_days" {
  description = "Waiting period before the bucket's KMS key is deleted after destroy."
  type        = number
  default     = 30

  validation {
    condition     = var.kms_deletion_window_in_days >= 7 && var.kms_deletion_window_in_days <= 30
    error_message = "kms_deletion_window_in_days must be between 7 and 30."
  }
}

variable "noncurrent_version_retention_days" {
  description = "Days to keep noncurrent object versions before expiry."
  type        = number
  default     = 30

  validation {
    condition     = var.noncurrent_version_retention_days >= 1 && floor(var.noncurrent_version_retention_days) == var.noncurrent_version_retention_days
    error_message = "noncurrent_version_retention_days must be a whole number >= 1."
  }
}

variable "access_log_bucket" {
  description = "Name of an existing bucket that receives S3 server access logs (required: audit trail for asset reads)."
  type        = string

  validation {
    # S3 general purpose bucket naming rules. Periods are excluded on purpose:
    # AWS notes they break virtual-host-style addressing over HTTPS.
    condition = (
      can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.access_log_bucket))
      && !anytrue([for p in ["xn--", "sthree-", "amzn-s3-demo-"] : startswith(var.access_log_bucket, p)])
      && !anytrue([for x in ["-s3alias", "--ol-s3", "--x-s3", "--table-s3", "-an"] : endswith(var.access_log_bucket, x)])
    )
    error_message = "access_log_bucket must be a valid S3 bucket name: 3-63 chars of lowercase letters, digits and '-' (no periods), without reserved prefixes or suffixes."
  }

  validation {
    condition     = var.access_log_bucket != var.bucket_name
    error_message = "access_log_bucket must be a different bucket from bucket_name."
  }
}

variable "tags" {
  description = "Tags applied to all taggable resources (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
