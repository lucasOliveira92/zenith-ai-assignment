# IAM roles for in-cluster controllers, via EKS Pod Identity (AWS's
# recommendation; the app's runtime role stays IRSA, as the brief asks).
# The controllers themselves are installed through GitOps.

# AWS Load Balancer Controller. Policy: the module's built-in copy of the
# controller's iam_policy.json (diff vs the deployed release: see docs).
module "aws_lb_controller" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.12"

  name = "${var.cluster_name}-aws-lb-controller"

  attach_aws_lb_controller_policy = true

  associations = {
    this = {
      cluster_name    = var.cluster_name
      namespace       = "kube-system"
      service_account = "aws-load-balancer-controller"
    }
  }

  tags = var.tags
}

# External Secrets Operator: copies Secrets Manager values into Kubernetes
# Secrets, so only this role reads Secrets Manager.
module "external_secrets" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.12"

  name = "${var.cluster_name}-external-secrets"

  attach_external_secrets_policy        = true
  external_secrets_secrets_manager_arns = var.secrets_manager_arns
  # Secrets use the AWS managed key (aws/secretsmanager), whose key policy
  # already allows use through Secrets Manager: no kms:Decrypt grant needed.
  external_secrets_kms_decrypt_all_keys = false

  associations = {
    this = {
      cluster_name    = var.cluster_name
      namespace       = "external-secrets"
      service_account = "external-secrets"
    }
  }

  tags = var.tags
}
