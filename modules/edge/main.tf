# Cloudflare in front of the ALB: DNS, HTTPS-only zone settings, WAF managed
# rules (when enabled) and Cloudflare for SaaS custom hostnames for merchants.

locals {
  alb_hostname       = "alb.${var.zone_name}"
  checkout_hostname  = "checkout.${var.zone_name}"
  customers_hostname = "customers.${var.zone_name}"

  # Cloudflare WAF managed ruleset IDs
  # (https://developers.cloudflare.com/terraform/examples-by-product/security/waf-managed-rulesets/).
  managed_rulesets = {
    cloudflare_managed = "efb7b8c949ac4650a09736fc376e9aee"
    owasp_core         = "4814384a9e5d4991b9815dcfc25d2f1f"
  }
}

# --- DNS --------------------------------------------------------------------

# The only name that leads to AWS. Proxied: visitors never connect to it.
resource "cloudflare_dns_record" "alb" {
  zone_id = var.zone_id
  name    = local.alb_hostname
  type    = "CNAME"
  content = var.alb_dns_name
  proxied = true
  ttl     = 1 # automatic (required for proxied records)
  comment = "ALB created by the AWS Load Balancer Controller"
}

# Zenith's own checkout address.
resource "cloudflare_dns_record" "checkout" {
  zone_id = var.zone_id
  name    = local.checkout_hostname
  type    = "CNAME"
  content = local.alb_hostname
  proxied = true
  ttl     = 1
}

# What merchants point their domain at (CNAME target).
resource "cloudflare_dns_record" "customers" {
  zone_id = var.zone_id
  name    = local.customers_hostname
  type    = "CNAME"
  content = local.alb_hostname
  proxied = true
  ttl     = 1
  comment = "CNAME target for merchant custom hostnames"
}

# --- HTTPS only ---------------------------------------------------------------

# Full (strict): HTTPS to the ALB, certificate verified.
resource "cloudflare_zone_setting" "ssl" {
  zone_id    = var.zone_id
  setting_id = "ssl"
  value      = "strict"
}

# Redirect http:// at the edge, so no plain HTTP reaches the ALB.
resource "cloudflare_zone_setting" "always_use_https" {
  zone_id    = var.zone_id
  setting_id = "always_use_https"
  value      = "on"
}

resource "cloudflare_zone_setting" "min_tls_version" {
  zone_id    = var.zone_id
  setting_id = "min_tls_version"
  value      = "1.2"
}

# --- WAF --------------------------------------------------------------------

# Managed rulesets on every request in the zone, with Cloudflare's default
# actions. `ref` keeps rule IDs stable across changes.
resource "cloudflare_ruleset" "waf_managed" {
  count = var.waf_enabled ? 1 : 0

  zone_id     = var.zone_id
  name        = "WAF managed rulesets"
  description = "Cloudflare Managed and OWASP Core rulesets, default actions"
  kind        = "zone"
  phase       = "http_request_firewall_managed"

  rules = [for name, id in local.managed_rulesets : {
    ref               = "execute_${name}"
    description       = "Execute ${name}"
    expression        = "true"
    action            = "execute"
    action_parameters = { id = id }
  }]
}

# --- Cloudflare for SaaS --------------------------------------------------------

# Required by Cloudflare for SaaS. Every custom hostname below sets a custom
# origin instead, so the ALB certificate matches the name Cloudflare connects
# with.
resource "cloudflare_custom_hostname_fallback_origin" "this" {
  zone_id = var.zone_id
  origin  = cloudflare_dns_record.alb.name
}

resource "cloudflare_custom_hostname" "merchant" {
  for_each = toset(var.merchant_hostnames)

  zone_id              = var.zone_id
  hostname             = each.value
  custom_origin_server = cloudflare_dns_record.alb.name

  # TXT validation: the certificate can be issued before the merchant moves
  # traffic.
  ssl = {
    method = "txt"
    type   = "dv"
  }

  depends_on = [cloudflare_custom_hostname_fallback_origin.this]
}
