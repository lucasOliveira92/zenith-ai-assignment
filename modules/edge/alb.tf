# AWS side of the edge: the ALB's certificate and security group. The ALB
# itself is created by the Load Balancer Controller from the Ingress, which
# references both by ID.

locals {
  # Cloudflare IPv4 ranges from https://www.cloudflare.com/ips-v4, retrieved
  # 2026-12-28. Pinned rather than read at plan time; refresh when Cloudflare
  # changes them.
  cloudflare_ipv4_ranges = [
    "173.245.48.0/20",
    "103.21.244.0/22",
    "103.22.200.0/22",
    "103.31.4.0/22",
    "141.101.64.0/18",
    "108.162.192.0/18",
    "190.93.240.0/20",
    "188.114.96.0/20",
    "197.234.240.0/22",
    "198.41.128.0/17",
    "162.158.0.0/15",
    "104.16.0.0/13",
    "104.24.0.0/14",
    "172.64.0.0/13",
    "131.0.72.0/22",
  ]
}

# --- Certificate --------------------------------------------------------------

# Cloudflare connects with alb.<zone> for merchant traffic (custom origin) and
# checkout.<zone> for the platform's own hostname. ACM renews it while the validation
# record stays in place.
locals {
  certificate_names = [local.alb_hostname, local.checkout_hostname]
  # ACM's validation records, by name; known only after the certificate is
  # requested, so they are only used as values below, never as keys.
  validation_options = {
    for dvo in aws_acm_certificate.alb.domain_validation_options : dvo.domain_name => dvo
  }
}

resource "aws_acm_certificate" "alb" {
  domain_name               = local.alb_hostname
  subject_alternative_names = [local.checkout_hostname]
  validation_method         = "DNS"
  tags                      = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

# DNS-only (not proxied). ACM returns names and values with a trailing dot;
# provider 5.24.0 compares CNAME content literally, so the dot is trimmed.
resource "cloudflare_dns_record" "acm_validation" {
  for_each = toset(local.certificate_names)

  zone_id = var.zone_id
  name    = trimsuffix(local.validation_options[each.key].resource_record_name, ".")
  type    = local.validation_options[each.key].resource_record_type
  content = trimsuffix(local.validation_options[each.key].resource_record_value, ".")
  proxied = false
  ttl     = 60
  comment = "ACM validation for ${each.key}"
}

resource "aws_acm_certificate_validation" "alb" {
  certificate_arn         = aws_acm_certificate.alb.arn
  validation_record_fqdns = [for r in cloudflare_dns_record.acm_validation : r.name]
}

# --- Security group -----------------------------------------------------------

# Attached to the ALB through the Ingress. Only Cloudflare can connect, so the
# ALB can't be reached directly from the internet.
resource "aws_security_group" "alb" {
  name_prefix = "${replace(var.zone_name, ".", "-")}-alb-"
  description = "ALB behind Cloudflare: HTTPS from Cloudflare only"
  vpc_id      = var.vpc_id
  tags        = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "https_from_cloudflare" {
  for_each = toset(local.cloudflare_ipv4_ranges)

  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from Cloudflare"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = each.value
  tags              = var.tags
}

# The ALB only talks to pods (target type ip) inside the VPC.
resource "aws_vpc_security_group_egress_rule" "to_targets" {
  security_group_id = aws_security_group.alb.id
  description       = "To app pods"
  ip_protocol       = "tcp"
  from_port         = var.target_port
  to_port           = var.target_port
  cidr_ipv4         = var.vpc_cidr
  tags              = var.tags
}
