# The hosted zone is deliberately external to the lab lifecycle. Its NS
# delegation survives lab teardown, allowing DNS to follow a recreated ALB.
data "aws_route53_zone" "erp_public" {
  count        = var.enable_managed_erp_tls ? 1 : 0
  zone_id      = var.erp_route53_zone_id
  private_zone = false
}

resource "aws_acm_certificate" "erp" {
  count             = var.enable_managed_erp_tls ? 1 : 0
  domain_name       = var.erp_dns_name
  validation_method = "DNS"
  tags              = merge(local.common_tags, { Purpose = "erp-https" })

  lifecycle {
    create_before_destroy = true
    precondition {
      condition = try(
        var.erp_dns_name == trimsuffix(lower(data.aws_route53_zone.erp_public[0].name), ".") ||
        endswith(var.erp_dns_name, ".${trimsuffix(lower(data.aws_route53_zone.erp_public[0].name), ".")}"),
        false
      )
      error_message = "El nombre ERP debe pertenecer a la zona pública Route 53 indicada."
    }
  }
}

resource "aws_route53_record" "erp_certificate_validation" {
  count   = var.enable_managed_erp_tls ? 1 : 0
  zone_id = data.aws_route53_zone.erp_public[0].zone_id
  name    = one(aws_acm_certificate.erp[0].domain_validation_options).resource_record_name
  type    = one(aws_acm_certificate.erp[0].domain_validation_options).resource_record_type
  records = [one(aws_acm_certificate.erp[0].domain_validation_options).resource_record_value]
  ttl     = 60
}

resource "aws_acm_certificate_validation" "erp" {
  count                   = var.enable_managed_erp_tls ? 1 : 0
  certificate_arn         = aws_acm_certificate.erp[0].arn
  validation_record_fqdns = [aws_route53_record.erp_certificate_validation[0].fqdn]
}

locals {
  erp_alb_certificate_arn = var.enable_managed_erp_tls ? aws_acm_certificate_validation.erp[0].certificate_arn : (var.external_erp_https_enabled ? aws_acm_certificate_validation.external_erp[0].certificate_arn : var.alb_certificate_arn)
  erp_alb_https_enabled   = var.enable_managed_erp_tls || var.external_erp_https_enabled || var.alb_certificate_arn != ""
}

resource "aws_route53_record" "erp" {
  count   = var.enable_managed_erp_tls ? 1 : 0
  zone_id = data.aws_route53_zone.erp_public[0].zone_id
  name    = var.erp_dns_name
  type    = "A"

  alias {
    name                   = aws_lb.web.dns_name
    zone_id                = aws_lb.web.zone_id
    evaluate_target_health = true
  }
}
