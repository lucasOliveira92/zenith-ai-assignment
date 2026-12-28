# Plan-only tests for modules/platform-roles. No AWS account: placeholder
# credentials, every run uses `command = plan`. The policies are built inside
# the community module and aren't exposed, so these tests guard the
# associations and inputs; the plan output shows the policies.
#
# Run: cd modules/platform-roles && terraform init && terraform test

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "stub"
  secret_key                  = "stub"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  cluster_name         = "test"
  secrets_manager_arns = ["arn:aws:secretsmanager:eu-west-1:111111111111:secret:zenith-test/*"]
}

run "associations_target_the_controllers" {
  command = plan

  assert {
    condition     = module.aws_lb_controller.associations["this"].namespace == "kube-system" && module.aws_lb_controller.associations["this"].service_account == "aws-load-balancer-controller"
    error_message = "Load Balancer Controller role must be bound to kube-system/aws-load-balancer-controller only."
  }

  assert {
    condition     = module.external_secrets.associations["this"].namespace == "external-secrets" && module.external_secrets.associations["this"].service_account == "external-secrets"
    error_message = "External Secrets role must be bound to external-secrets/external-secrets only."
  }
}

run "rejects_non_secrets_manager_arn" {
  command = plan
  variables {
    secrets_manager_arns = ["arn:aws:s3:::bucket"]
  }
  expect_failures = [var.secrets_manager_arns]
}
