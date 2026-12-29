# Plan-only tests for modules/edge. No AWS or Cloudflare account: placeholder
# AWS credentials, no Cloudflare token (provider 5.24.0 makes no API calls
# during plan), every run uses `command = plan`.
#
# Run: cd modules/edge && terraform init && terraform test

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "stub"
  secret_key                  = "stub"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

provider "cloudflare" {}

variables {
  zone_id            = "00000000000000000000000000000001"
  zone_name          = "prod.zenith.example"
  alb_dns_name       = "k8s-checkout-0000000000.eu-west-1.elb.amazonaws.com"
  merchant_hostnames = ["pay.northwind-coffee.example"]
  waf_enabled        = true
  vpc_id             = "vpc-00000000000000000"
  vpc_cidr           = "10.20.0.0/16"
}

run "waf_managed_rulesets_when_enabled" {
  command = plan

  assert {
    condition     = length(cloudflare_ruleset.waf_managed) == 1
    error_message = "WAF ruleset must exist when waf_enabled = true."
  }

  assert {
    condition     = cloudflare_ruleset.waf_managed[0].phase == "http_request_firewall_managed" && cloudflare_ruleset.waf_managed[0].kind == "zone"
    error_message = "Managed rulesets must be deployed in the zone's managed WAF phase."
  }

  assert {
    condition = toset([for r in cloudflare_ruleset.waf_managed[0].rules : r.action_parameters.id]) == toset([
      "efb7b8c949ac4650a09736fc376e9aee", # Cloudflare Managed Ruleset
      "4814384a9e5d4991b9815dcfc25d2f1f", # Cloudflare OWASP Core Ruleset
    ])
    error_message = "Exactly the Cloudflare Managed and OWASP Core rulesets must be executed."
  }

  assert {
    condition = alltrue([for r in cloudflare_ruleset.waf_managed[0].rules :
    r.expression == "true" && r.action == "execute" && r.ref != null])
    error_message = "Each ruleset must run on every request (expression true), with a stable ref."
  }
}

run "no_waf_when_disabled" {
  command = plan

  variables {
    waf_enabled = false
  }

  assert {
    condition     = length(cloudflare_ruleset.waf_managed) == 0
    error_message = "No WAF ruleset when waf_enabled = false (staging)."
  }
}

run "https_only_zone_settings" {
  command = plan

  assert {
    condition     = cloudflare_zone_setting.ssl.value == "strict"
    error_message = "SSL mode must be Full (strict)."
  }

  assert {
    condition     = cloudflare_zone_setting.always_use_https.value == "on"
    error_message = "HTTP must be redirected to HTTPS at the edge."
  }

  assert {
    condition     = cloudflare_zone_setting.min_tls_version.value == "1.2"
    error_message = "Minimum TLS version must be 1.2."
  }
}

run "dns_and_merchants_go_through_alb_record" {
  command = plan

  assert {
    condition     = cloudflare_dns_record.alb.content == var.alb_dns_name && cloudflare_dns_record.alb.proxied
    error_message = "alb.<zone> must be a proxied CNAME to the ALB."
  }

  assert {
    condition = alltrue([for r in [cloudflare_dns_record.checkout, cloudflare_dns_record.customers] :
    r.content == "alb.prod.zenith.example" && r.proxied])
    error_message = "checkout.<zone> and customers.<zone> must be proxied CNAMEs to alb.<zone>."
  }

  assert {
    condition = alltrue([for h in cloudflare_custom_hostname.merchant :
    h.custom_origin_server == "alb.prod.zenith.example" && h.ssl.method == "txt" && h.ssl.type == "dv"])
    error_message = "Every merchant hostname must use alb.<zone> as custom origin (strict TLS) and TXT/DV certificates."
  }

  assert {
    condition     = cloudflare_custom_hostname_fallback_origin.this.origin == "alb.prod.zenith.example"
    error_message = "Fallback origin must be alb.<zone>."
  }
}

run "certificate_covers_names_cloudflare_connects_with" {
  command = plan

  assert {
    condition     = aws_acm_certificate.alb.domain_name == "alb.prod.zenith.example"
    error_message = "Certificate must be issued for alb.<zone>."
  }

  assert {
    condition     = toset(aws_acm_certificate.alb.subject_alternative_names) == toset(["alb.prod.zenith.example", "checkout.prod.zenith.example"])
    error_message = "Certificate must cover exactly alb.<zone> and checkout.<zone> (no wildcard)."
  }
}

run "acm_validation_record_has_no_trailing_dot" {
  command = plan

  # Plan-only: apply the override at plan time, when ACM's records would
  # otherwise be unknown.
  override_resource {
    target          = aws_acm_certificate.alb
    override_during = plan
    values = {
      arn = "arn:aws:acm:eu-west-1:111111111111:certificate/00000000-0000-0000-0000-000000000000"
      domain_validation_options = [
        {
          domain_name           = "alb.prod.zenith.example"
          resource_record_name  = "_abc.alb.prod.zenith.example."
          resource_record_type  = "CNAME"
          resource_record_value = "_def.acm-validations.aws."
        },
        {
          domain_name           = "checkout.prod.zenith.example"
          resource_record_name  = "_ghi.checkout.prod.zenith.example."
          resource_record_type  = "CNAME"
          resource_record_value = "_jkl.acm-validations.aws."
        },
      ]
    }
  }

  assert {
    condition = alltrue([for r in cloudflare_dns_record.acm_validation :
    !endswith(r.name, ".") && !endswith(r.content, ".") && !r.proxied])
    error_message = "ACM validation records must be DNS-only, with no trailing dot (provider 5.24.0 compares CNAME content literally)."
  }

  assert {
    condition     = cloudflare_dns_record.acm_validation["alb.prod.zenith.example"].content == "_def.acm-validations.aws"
    error_message = "Validation record content must be ACM's value without the trailing dot."
  }
}

run "alb_accepts_https_from_cloudflare_only" {
  command = plan

  assert {
    condition = alltrue([for r in aws_vpc_security_group_ingress_rule.https_from_cloudflare :
    r.ip_protocol == "tcp" && r.from_port == 443 && r.to_port == 443])
    error_message = "The ALB must only accept TCP 443."
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.https_from_cloudflare) == 15 && !contains([for r in aws_vpc_security_group_ingress_rule.https_from_cloudflare : r.cidr_ipv4], "0.0.0.0/0")
    error_message = "Inbound must be Cloudflare's 15 IPv4 ranges, never 0.0.0.0/0."
  }

  assert {
    condition = (
      aws_vpc_security_group_egress_rule.to_targets.cidr_ipv4 == "10.20.0.0/16" &&
      aws_vpc_security_group_egress_rule.to_targets.from_port == 8080 &&
      aws_vpc_security_group_egress_rule.to_targets.to_port == 8080
    )
    error_message = "Outbound must be limited to the app port inside the VPC."
  }
}

run "rejects_non_alb_hostname" {
  command = plan

  variables {
    alb_dns_name = "origin.example.com"
  }

  expect_failures = [var.alb_dns_name]
}

run "rejects_invalid_zone_id" {
  command = plan

  variables {
    zone_id = "not-a-zone-id"
  }

  expect_failures = [var.zone_id]
}

run "rejects_zone_name_with_trailing_dot" {
  command = plan

  variables {
    zone_name = "prod.zenith.example."
  }

  expect_failures = [var.zone_name]
}
