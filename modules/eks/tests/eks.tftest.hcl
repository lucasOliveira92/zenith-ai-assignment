# Plan-only tests for modules/eks. No AWS account: placeholder credentials,
# every run uses `command = plan`. The community modules read the account ID
# during plan (data "aws_caller_identity"); override_data answers those reads
# here, as scripts/fake_sts.py does for the env plans.
#
# Run: cd modules/eks && terraform init && terraform test

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "stub"
  secret_key                  = "stub"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

override_data {
  target = module.eks.data.aws_caller_identity.current
  values = { account_id = "111111111111", arn = "arn:aws:iam::111111111111:user/test" }
}

override_data {
  target = module.eks.module.kms.data.aws_caller_identity.current
  values = { account_id = "111111111111", arn = "arn:aws:iam::111111111111:user/test" }
}

override_data {
  target = module.karpenter.data.aws_caller_identity.current
  values = { account_id = "111111111111", arn = "arn:aws:iam::111111111111:user/test" }
}

variables {
  name            = "test"
  vpc_id          = "vpc-0123456789abcdef0"
  subnet_ids      = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
  instance_types  = ["t4g.large"]
  min_size        = 2
  max_size        = 3
  desired_size    = 2
  admin_role_arns = ["arn:aws:iam::111111111111:role/platform-admin"]
}

run "core_addons_are_pinned" {
  command = plan

  assert {
    condition     = keys(local.addons) == ["coredns", "eks-pod-identity-agent", "kube-proxy", "vpc-cni"]
    error_message = "Exactly the four core add-ons must be managed."
  }

  assert {
    condition     = alltrue([for a in values(local.addons) : can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+-eksbuild\\.[0-9]+$", a.addon_version))])
    error_message = "Every add-on must have a pinned version (no most_recent)."
  }

  assert {
    condition     = local.addons["vpc-cni"].before_compute && local.addons["eks-pod-identity-agent"].before_compute
    error_message = "vpc-cni and the Pod Identity agent must be installed before the nodes."
  }
}

run "node_group_is_graviton_and_pinned" {
  command = plan

  assert {
    condition     = local.node_groups.system.ami_type == "AL2023_ARM_64_STANDARD"
    error_message = "System nodes must use the arm64 AL2023 image."
  }

  assert {
    condition     = !local.node_groups.system.use_latest_ami_release_version && local.node_groups.system.ami_release_version == var.ami_release_version
    error_message = "Node image must be pinned, not resolved at plan time."
  }
}

run "admins_are_explicit_cluster_admins" {
  command = plan

  assert {
    condition = alltrue([
      for e in values(local.access_entries) :
      contains(var.admin_role_arns, e.principal_arn) &&
      e.policy_associations.cluster_admin.policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy" &&
      e.policy_associations.cluster_admin.access_scope.type == "cluster"
    ]) && length(local.access_entries) == length(var.admin_role_arns)
    error_message = "Each admin role must get exactly one cluster-scoped admin entry."
  }
}

run "rejects_x86_instances" {
  command = plan
  variables {
    instance_types = ["m7i.large"]
  }
  expect_failures = [var.instance_types]
}

run "rejects_unpinned_version" {
  command = plan
  variables {
    kubernetes_version = "latest"
  }
  expect_failures = [var.kubernetes_version]
}

run "rejects_empty_admins" {
  command = plan
  variables {
    admin_role_arns = []
  }
  expect_failures = [var.admin_role_arns]
}
