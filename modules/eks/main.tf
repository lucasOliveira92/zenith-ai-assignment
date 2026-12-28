# EKS cluster, system node group and Karpenter's AWS side, using the
# community modules with their defaults wherever possible. Reasons and
# sources: docs/part-2-infrastructure.md.

locals {
  # Core add-ons as EKS-managed add-ons, pinned. The module creates the
  # cluster without EKS's self-managed defaults, so nodes need these.
  # vpc-cni and the Pod Identity agent are installed before the nodes.
  addons = {
    vpc-cni = {
      addon_version  = var.addon_versions.vpc_cni
      before_compute = true
    }
    eks-pod-identity-agent = {
      addon_version  = var.addon_versions.eks_pod_identity_agent
      before_compute = true
    }
    kube-proxy = {
      addon_version = var.addon_versions.kube_proxy
    }
    coredns = {
      addon_version = var.addon_versions.coredns
    }
  }

  # Cluster admins are explicit roles, not whoever ran apply.
  access_entries = {
    for i, arn in var.admin_role_arns : "admin-${i}" => {
      principal_arn = arn
      policy_associations = {
        cluster_admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    }
  }

  # System node group: CoreDNS, Karpenter, ArgoCD. Karpenter launches the
  # application nodes (NodePools are applied through GitOps).
  node_groups = {
    system = {
      ami_type       = "AL2023_ARM_64_STANDARD"
      instance_types = var.instance_types

      # Pinned node image instead of "latest at plan time" (an SSM lookup).
      use_latest_ami_release_version = false
      ami_release_version            = var.ami_release_version

      min_size     = var.min_size
      max_size     = var.max_size
      desired_size = var.desired_size
    }
  }
}

# Trivy suppression (reason in docs/part-2-infrastructure.md):
# - AWS-0104: node outbound traffic is open by design (AWS APIs, external
#   registries; security groups can't filter by domain). Restricting it is a
#   separate project, with its own cost.
#trivy:ignore:AWS-0104
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.31"

  name               = var.name
  kubernetes_version = var.kubernetes_version
  vpc_id             = var.vpc_id
  subnet_ids         = var.subnet_ids

  # All control-plane log types (module default is audit, api, authenticator).
  # Cost: CloudWatch Logs ingestion and storage; see docs/part-2-infrastructure.md.
  enabled_log_types = ["api", "audit", "authenticator", "controllerManager", "scheduler"]

  addons                  = local.addons
  access_entries          = local.access_entries
  eks_managed_node_groups = local.node_groups

  # Karpenter finds the node security group by this tag (subnets are tagged
  # in modules/network).
  node_security_group_tags = { "karpenter.sh/discovery" = var.name }

  tags = var.tags
}

# Trivy suppression (reason in docs/part-2-infrastructure.md):
# - AWS-0342: iam:PassRole is scoped to Karpenter's node role only, with
#   iam:PassedToService = EC2. Karpenter needs it to launch nodes with that role.
#
# Karpenter's AWS side: controller role (EKS Pod Identity), node role,
# interruption queue and rules. The controller itself is installed by GitOps.
#trivy:ignore:AWS-0342
module "karpenter" {
  source  = "terraform-aws-modules/eks/aws//modules/karpenter"
  version = "~> 21.31"

  cluster_name = module.eks.cluster_name

  tags = var.tags
}
