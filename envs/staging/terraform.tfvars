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

# STUB: no database is provisioned. The value says what it is: nothing here
# is secret (IAM database authentication, no password).
postgres = {
  host     = "dummy-stub-value-that-can-go-in-code.invalid"
  port     = 5432
  database = "checkout"
  username = "checkout_api"
}

# Placeholder zone ID (no real Cloudflare account); see README "Stubs".
cloudflare_zone_id = "00000000000000000000000000000001"
zone_name          = "staging.zenith.example"

# STUB until the first ingress deploy creates the ALB; see README "Stubs".
alb_dns_name = "stub-alb-not-deployed.eu-west-1.elb.amazonaws.com"

# STUB merchant (fictional); see README "Stubs".
merchant_hostnames = ["pay.staging.northwind-coffee.example"]

# No WAF in staging; the reason and the risk are in docs/part-2-infrastructure.md.
waf_enabled = false

# Daily spend guardrail (COST_NOTES.md). DESIGN ASSUMPTION: about $10/day
# fixed (control plane, 2 system nodes, 3 NAT gateways); $20 leaves room for
# Spot capacity and tests.
daily_budget_usd    = 20
budget_alert_emails = ["platform-alerts@zenith.example"] # placeholder address
