# Placeholder account ID (no real AWS account); see README "Stubs".
environment = "shared"
account_id  = "333333333333"

ecr_repository_names = ["checkout-api"]
# Placeholder staging and prod account IDs (match envs/*/terraform.tfvars).
ecr_pull_account_ids = ["111111111111", "222222222222"]

# Immutable OIDC subject format (owner@owner-id/name@repo-id), as GitHub's
# OIDC subject API reports it for this repository.
github_repository = "lucasOliveira92@17318371/zenith-ai-assignment@1512836376"
ci_allowed_refs   = ["refs/heads/main", "refs/tags/v*"]

# Daily spend guardrail (COST_NOTES.md). DESIGN ASSUMPTION: the shared
# account only stores images (cents a day); $5 flags anything unexpected.
daily_budget_usd    = 5
budget_alert_emails = ["platform-alerts@zenith.example"] # placeholder address
