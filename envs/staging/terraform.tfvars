# Placeholder account ID (no real AWS account); see README "Stubs".
environment = "staging"
account_id  = "111111111111"
vpc_cidr    = "10.10.0.0/16"

# System node group: 2 burstable Graviton nodes (staging is mostly idle).
node_instance_types = ["t4g.large"]
node_min_size       = 2
node_max_size       = 3
node_desired_size   = 2

# Placeholder role (no real AWS account); see README "Stubs".
eks_admin_role_arns = ["arn:aws:iam::111111111111:role/platform-admin"]
