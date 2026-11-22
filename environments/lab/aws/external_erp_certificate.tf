# DNS is managed by the subdomain owner. Keep the certificate in Terraform,
# while the owner maintains the ACM validation CNAME outside this workspace.
variable "external_erp_certificate_domain" {
  description = "Nombre DNS del certificado ACM cuando la validación se realiza fuera de Route 53."
  type        = string
  default     = ""

  validation {
    condition = var.external_erp_certificate_domain == "" || (
      length(var.external_erp_certificate_domain) <= 253 &&
      can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", var.external_erp_certificate_domain)) &&
      alltrue([for label in split(".", var.external_erp_certificate_domain) : length(label) <= 63])
    )
    error_message = "El nombre del certificado debe ser un dominio público válido en minúsculas."
  }
}

variable "external_erp_https_enabled" {
  description = "Activa el listener HTTPS con el certificado validado mediante DNS externo."
  type        = bool
  default     = false
  validation {
    condition     = !var.external_erp_https_enabled || (var.external_erp_certificate_domain != "" && !var.enable_cloudfront && !var.enable_managed_erp_tls && var.alb_certificate_arn == "" && !var.enable_intercloud_vpn)
    error_message = "HTTPS externo requiere un dominio y no admite CloudFront, el certificado Route 53, otro ARN ni la VPN administrada."
  }
}

resource "aws_acm_certificate" "external_erp" {
  count             = var.external_erp_certificate_domain != "" ? 1 : 0
  domain_name       = var.external_erp_certificate_domain
  validation_method = "DNS"
  tags              = merge(local.common_tags, { Purpose = "erp-https" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate_validation" "external_erp" {
  count           = var.external_erp_https_enabled ? 1 : 0
  certificate_arn = aws_acm_certificate.external_erp[0].arn
}

output "external_erp_https_enabled" {
  value = var.external_erp_https_enabled
}

output "external_erp_certificate_domain" {
  value = var.external_erp_certificate_domain
}

output "external_erp_certificate_validation_records" {
  description = "Registros CNAME que debe mantener el administrador DNS externo."
  value = [for option in try(aws_acm_certificate.external_erp[0].domain_validation_options, []) : {
    name  = option.resource_record_name
    type  = option.resource_record_type
    value = option.resource_record_value
  }]
}
