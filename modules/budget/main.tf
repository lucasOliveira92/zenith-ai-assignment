# Daily cost guardrail for one AWS account: one email when a day's actual
# spend passes the limit. AWS Budgets data is "updated up to three times a
# day", so the alert can arrive hours after the spend; the fast limit on
# scale-out is Karpenter's NodePool `limits`. See COST_NOTES.md.
resource "aws_budgets_budget" "daily" {
  name         = var.name
  account_id   = var.account_id
  budget_type  = "COST"
  time_unit    = "DAILY"
  limit_amount = tostring(var.daily_limit_usd)
  limit_unit   = "USD"

  # Actual spend, not forecast: forecasts need about 5 weeks of usage data.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.alert_emails
  }

  tags = var.tags
}
