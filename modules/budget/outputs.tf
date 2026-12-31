output "budget_name" {
  description = "Name of the daily budget."
  value       = aws_budgets_budget.daily.name
}
