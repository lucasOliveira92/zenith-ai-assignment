variable "bucket_name" {
  description = "Globally unique name of the log bucket."
  type        = string
}

variable "account_id" {
  description = "AWS account that owns the source buckets (aws:SourceAccount in the delivery policy)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "source_bucket_names" {
  description = "Buckets allowed to deliver server access logs here (same account and region)."
  type        = list(string)

  validation {
    condition     = length(var.source_bucket_names) > 0
    error_message = "source_bucket_names must not be empty."
  }
}

variable "expiration_days" {
  description = "Days to keep log objects."
  type        = number
  default     = 90
}

variable "noncurrent_version_retention_days" {
  description = "Days to keep overwritten or deleted log versions."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags applied to all taggable resources (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
