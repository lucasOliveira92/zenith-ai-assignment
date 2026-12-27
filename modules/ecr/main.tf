# Trivy suppressions (reasons in docs/part-2-infrastructure.md):
# - AWS-0030: scanning is configured at registry level
#   (aws_ecr_registry_scanning_configuration in envs/shared). AWS: the
#   repository-level API "is being deprecated, in favor of specifying the image
#   scanning configuration at the registry level".
# - AWS-0033: AWS-managed AES-256 on purpose: images hold no secrets, and a KMS
#   key would need decrypt grants for every pulling account.
#trivy:ignore:AWS-0030
#trivy:ignore:AWS-0033
resource "aws_ecr_repository" "this" {
  for_each = var.repository_names

  name = each.value

  # A tag always means the same image: pushing an existing tag fails with
  # ImageTagAlreadyExistsException. Deploy by sha/semver tag or digest, never
  # `latest`.
  image_tag_mutability = "IMMUTABLE"

  # AWS-managed AES-256 (the default), stated explicitly. Encryption can't be
  # changed after the repository is created.
  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = var.tags
}

# Cross-account, read-only pull for the workload accounts. The principal is
# the account: each account decides through its own IAM which roles (the EKS
# node role) may pull. ecr:GetAuthorizationToken can't be granted here; it
# goes in the node role's IAM policy.
data "aws_iam_policy_document" "pull" {
  statement {
    sid    = "CrossAccountPull"
    effect = "Allow"
    actions = [
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
    ]

    principals {
      type        = "AWS"
      identifiers = [for a in sort(tolist(var.pull_account_ids)) : "arn:aws:iam::${a}:root"]
    }
  }
}

resource "aws_ecr_repository_policy" "this" {
  for_each = aws_ecr_repository.this

  repository = each.value.name
  policy     = data.aws_iam_policy_document.pull.json
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each = aws_ecr_repository.this

  repository = each.value.name
  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after ${var.untagged_expiry_days} days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = var.untagged_expiry_days
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the newest ${var.max_tagged_images} tagged images"
        selection = {
          tagStatus      = "tagged"
          tagPatternList = ["*"]
          countType      = "imageCountMoreThan"
          countNumber    = var.max_tagged_images
        }
        action = { type = "expire" }
      },
    ]
  })
}
