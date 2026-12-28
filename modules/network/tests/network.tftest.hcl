# Plan-only tests for modules/network. No AWS account: placeholder
# credentials, every run uses `command = plan`. Subnet ranges are calculated
# from var.cidr, so they are known at plan time and can be asserted. The VPC
# module's flow logs read the account ID during plan; override_data answers
# that read here, as scripts/fake_sts.py does for the env plans.
#
# Run: cd modules/network && terraform init && terraform test

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "stub"
  secret_key                  = "stub"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

override_data {
  target = module.vpc.data.aws_caller_identity.current
  values = { account_id = "111111111111", arn = "arn:aws:iam::111111111111:user/test" }
}

variables {
  name = "test"
  cidr = "10.10.0.0/16"
}

run "subnet_layout" {
  command = plan

  assert {
    condition     = output.private_subnet_cidrs == ["10.10.0.0/19", "10.10.32.0/19", "10.10.64.0/19"]
    error_message = "Private subnets must be three /19s at the start of the range."
  }

  assert {
    condition     = output.public_subnet_cidrs == ["10.10.96.0/24", "10.10.97.0/24", "10.10.98.0/24"]
    error_message = "Public subnets must be three /24s starting at x.x.96.0."
  }
}

run "subnets_inside_range_and_not_overlapping" {
  command = plan

  # A subnet (prefix >= /16) is inside the /16 when its first address is.
  assert {
    condition = alltrue([
      for s in concat(output.private_subnet_cidrs, output.public_subnet_cidrs) :
      cidrsubnet("${cidrhost(s, 0)}/16", 0, 0) == var.cidr
    ])
    error_message = "A subnet falls outside the VPC range."
  }

  # Two ranges overlap only if one contains the other's first address.
  assert {
    condition = alltrue(flatten([
      for a in concat(output.private_subnet_cidrs, output.public_subnet_cidrs) : [
        for b in concat(output.private_subnet_cidrs, output.public_subnet_cidrs) :
        a == b || cidrsubnet("${cidrhost(b, 0)}/${split("/", a)[1]}", 0, 0) != a
      ]
    ]))
    error_message = "Subnets overlap."
  }
}

run "one_nat_gateway_per_zone" {
  command = plan

  assert {
    condition     = length(module.vpc.natgw_ids) == 3
    error_message = "Expected one NAT gateway per zone."
  }
}

run "rejects_non_16_range" {
  command = plan
  variables {
    cidr = "10.10.0.0/20"
  }
  expect_failures = [var.cidr]
}

run "rejects_non_network_address" {
  command = plan
  variables {
    cidr = "10.10.5.0/16"
  }
  expect_failures = [var.cidr]
}

run "rejects_single_zone" {
  command = plan
  variables {
    azs = ["eu-west-1a"]
  }
  expect_failures = [var.azs]
}
