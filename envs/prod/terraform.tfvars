# Placeholder account ID (no real AWS account); see README "Stubs".
environment = "prod"
account_id  = "222222222222"
vpc_cidr    = "10.20.0.0/16"

# System node group: one m7g.large per zone (steady, non-burstable CPU).
node_instance_types = ["m7g.large"]
node_min_size       = 3
node_max_size       = 4
node_desired_size   = 3

# Placeholder role (no real AWS account); see README "Stubs".
eks_admin_role_arns = ["arn:aws:iam::222222222222:role/platform-admin"]

# STUB: no database is provisioned. The value says what it is: nothing here
# is secret (IAM database authentication, no password).
postgres = {
  host     = "dummy-stub-value-that-can-go-in-code.invalid"
  port     = 5432
  database = "checkout"
  username = "checkout_api"
}

# Placeholder zone ID (no real Cloudflare account); see README "Stubs".
cloudflare_zone_id = "00000000000000000000000000000002"
zone_name          = "prod.zenith.example"

# STUB until the first ingress deploy creates the ALB; see README "Stubs".
alb_dns_name = "stub-alb-not-deployed.eu-west-1.elb.amazonaws.com"

# STUB merchant (fictional); see README "Stubs".
merchant_hostnames = ["pay.northwind-coffee.example"]

# WAF managed rulesets (Cloudflare Managed, OWASP Core) in prod only.
waf_enabled = true

# Daily spend guardrail (COST_NOTES.md). DESIGN ASSUMPTION: about $13/day
# fixed (control plane, 3 system nodes, 3 NAT gateways); $40 leaves room for
# Karpenter scale-out, the ALB and logs.
daily_budget_usd    = 40
budget_alert_emails = ["platform-alerts@zenith.example"] # placeholder address
