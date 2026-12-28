variable "name" {
  description = "Cluster name (e.g. zenith-staging). Also the Karpenter discovery tag value."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes minor version, pinned so plan needs no lookup and upgrades are deliberate."
  type        = string
  default     = "1.37"

  validation {
    condition     = can(regex("^1\\.[0-9]+$", var.kubernetes_version))
    error_message = "kubernetes_version must be a minor version such as 1.37."
  }
}

variable "addon_versions" {
  description = "Pinned EKS add-on versions: AWS's default for the Kubernetes version (aws eks describe-addon-versions)."
  type = object({
    vpc_cni                = string
    kube_proxy             = string
    coredns                = string
    eks_pod_identity_agent = string
  })
  default = {
    vpc_cni                = "v1.23.3-eksbuild.2"
    kube_proxy             = "v1.37.0-eksbuild.45"
    coredns                = "v1.14.7-eksbuild.42"
    eks_pod_identity_agent = "v1.4.1-eksbuild.3"
  }
}

variable "ami_release_version" {
  description = "Pinned EKS-optimized AL2023 arm64 node image release (SSM /aws/service/eks/optimized-ami/<k8s>/amazon-linux-2023/arm64/standard/recommended/release_version)."
  type        = string
  default     = "1.37.4-20261220"
}

variable "vpc_id" {
  description = "VPC the cluster runs in."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnet IDs for the control plane network interfaces and the node group."
  type        = list(string)
}

variable "instance_types" {
  description = "Instance types for the system node group. Graviton (arm64) to match the node image."
  type        = list(string)

  validation {
    condition     = length(var.instance_types) > 0 && alltrue([for t in var.instance_types : can(regex("^[a-z]+[0-9]+g[a-z]*\\.", t))])
    error_message = "instance_types must be Graviton types (e.g. m7g.large, t4g.large): the node image is arm64."
  }
}

variable "min_size" {
  description = "Minimum nodes in the system node group."
  type        = number
}

variable "max_size" {
  description = "Maximum nodes in the system node group."
  type        = number
}

variable "desired_size" {
  description = "Desired nodes in the system node group."
  type        = number
}

variable "admin_role_arns" {
  description = "IAM roles granted cluster admin through EKS access entries."
  type        = list(string)

  validation {
    condition     = length(var.admin_role_arns) > 0 && alltrue([for a in var.admin_role_arns : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", a))])
    error_message = "admin_role_arns must be a non-empty list of IAM role ARNs."
  }
}

variable "tags" {
  description = "Tags applied to taggable resources (merged with provider default_tags)."
  type        = map(string)
  default     = {}
}
