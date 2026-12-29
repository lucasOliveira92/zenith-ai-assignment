variable "account_id" {
  description = "AWS account ID the OIDC provider and role live in (used to build the provider ARN)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "github_repository" {
  description = "GitHub repository allowed to assume the role, as owner@owner-id/name@repo-id: the immutable OIDC subject format GitHub uses for repositories created after 2026-07-15."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9-]+@[0-9]+/[A-Za-z0-9._-]+@[0-9]+$", var.github_repository))
    error_message = "github_repository must be owner@owner-id/name@repo-id (immutable OIDC subject format), e.g. octo-org@123456/octo-repo@456789."
  }
}

variable "allowed_refs" {
  description = "Git refs whose workflow runs may assume the role. Wildcards allowed (e.g. refs/tags/v*)."
  type        = list(string)

  validation {
    condition     = length(var.allowed_refs) > 0 && alltrue([for r in var.allowed_refs : startswith(r, "refs/heads/") || startswith(r, "refs/tags/")])
    error_message = "allowed_refs must be non-empty and each entry must start with refs/heads/ or refs/tags/."
  }
}

variable "role_name" {
  description = "Name of the CI role."
  type        = string
  default     = "github-actions-ecr-push"
}

variable "ecr_repository_arns" {
  description = "ECR repositories the role may push to."
  type        = list(string)

  validation {
    condition     = length(var.ecr_repository_arns) > 0 && alltrue([for a in var.ecr_repository_arns : can(regex("^arn:aws[a-z-]*:ecr:[a-z0-9-]+:[0-9]{12}:repository/.+$", a))])
    error_message = "ecr_repository_arns must be a non-empty list of ECR repository ARNs."
  }
}

variable "tags" {
  description = "Tags applied to taggable resources (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
