variable "name" {
  description = "Budget name, unique within the account."
  type        = string
}

variable "account_id" {
  description = "AWS account the budget tracks."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "daily_limit_usd" {
  description = "Daily spend, in USD, above which the alert is sent."
  type        = number

  validation {
    condition     = var.daily_limit_usd > 0
    error_message = "daily_limit_usd must be positive."
  }
}

variable "alert_emails" {
  description = "Email addresses that receive the alert (AWS allows up to 10)."
  type        = list(string)

  validation {
    condition     = length(var.alert_emails) > 0 && length(var.alert_emails) <= 10
    error_message = "alert_emails must have between 1 and 10 addresses."
  }
}

variable "tags" {
  description = "Tags applied to the budget (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
