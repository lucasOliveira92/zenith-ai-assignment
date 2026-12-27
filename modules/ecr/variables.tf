variable "repository_names" {
  description = "ECR repositories to create (one per service image)."
  type        = set(string)

  validation {
    condition     = alltrue([for n in var.repository_names : can(regex("^[a-z0-9]+(?:[._-][a-z0-9]+)*(?:/[a-z0-9]+(?:[._-][a-z0-9]+)*)*$", n))])
    error_message = "Repository names must be lowercase letters, digits, and '.', '_', '-' or '/' separators."
  }
}

variable "pull_account_ids" {
  description = "AWS account IDs allowed to pull images (read-only), e.g. staging and prod."
  type        = set(string)

  validation {
    condition     = alltrue([for a in var.pull_account_ids : can(regex("^[0-9]{12}$", a))])
    error_message = "Each pull account ID must be a 12-digit AWS account ID."
  }
}

variable "max_tagged_images" {
  description = "Tagged images kept per repository (newest first). Bounds the rollback window; see COST_NOTES.md."
  type        = number
  default     = 500

  validation {
    condition     = var.max_tagged_images >= 1 && floor(var.max_tagged_images) == var.max_tagged_images
    error_message = "max_tagged_images must be a whole number >= 1."
  }
}

variable "untagged_expiry_days" {
  description = "Days after which untagged images (e.g. left by failed pushes) are expired."
  type        = number
  default     = 7

  validation {
    condition     = var.untagged_expiry_days >= 1 && floor(var.untagged_expiry_days) == var.untagged_expiry_days
    error_message = "untagged_expiry_days must be a whole number >= 1."
  }
}

variable "tags" {
  description = "Tags applied to the repositories (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
