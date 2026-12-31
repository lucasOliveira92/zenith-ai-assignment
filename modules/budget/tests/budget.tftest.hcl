# Plan-only tests for modules/budget. No AWS account: placeholder
# credentials, every run uses `command = plan`.
#
# Run: cd modules/budget && terraform init && terraform test

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "stub"
  secret_key                  = "stub"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  name            = "zenith-test-daily"
  account_id      = "111111111111"
  daily_limit_usd = 40
  alert_emails    = ["platform-alerts@zenith.example"]
}

run "daily_cost_budget_on_actual_spend" {
  command = plan

  assert {
    condition = (
      aws_budgets_budget.daily.budget_type == "COST" &&
      aws_budgets_budget.daily.time_unit == "DAILY" &&
      aws_budgets_budget.daily.limit_unit == "USD" &&
      tonumber(aws_budgets_budget.daily.limit_amount) == 40 &&
      aws_budgets_budget.daily.account_id == "111111111111"
    )
    error_message = "Must be a daily cost budget in USD for the given account and limit."
  }

  assert {
    condition = [for n in aws_budgets_budget.daily.notification : {
      comparison_operator = n.comparison_operator
      threshold           = n.threshold
      threshold_type      = n.threshold_type
      notification_type   = n.notification_type
      emails              = n.subscriber_email_addresses
      }] == [{
      comparison_operator = "GREATER_THAN"
      threshold           = 100
      threshold_type      = "PERCENTAGE"
      notification_type   = "ACTUAL"
      emails              = toset(["platform-alerts@zenith.example"])
    }]
    error_message = "One alert: actual spend above 100% of the limit, emailed."
  }
}

run "rejects_zero_limit" {
  command = plan

  variables {
    daily_limit_usd = 0
  }

  expect_failures = [var.daily_limit_usd]
}

run "rejects_no_email" {
  command = plan

  variables {
    alert_emails = []
  }

  expect_failures = [var.alert_emails]
}
