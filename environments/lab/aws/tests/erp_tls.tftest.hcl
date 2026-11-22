mock_provider "aws" {
  alias           = "primary"
  override_during = plan
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}
mock_provider "aws" {
  alias           = "secondary"
  override_during = plan
}
mock_provider "random" { override_during = plan }

variables {
  external_erp_certificate_domain = ""
  external_erp_https_enabled      = false
  enable_intercloud_vpn           = false
  enable_cloudfront               = false
  enable_tailscale_router         = false
  enable_tailscale_files_test     = false
  alb_certificate_arn             = ""
  notification_email              = ""
}

override_data {
  target = data.aws_availability_zones.available
  values = { names = ["us-east-1a", "us-east-1b"], zone_ids = ["use1-az1", "use1-az2"] }
}
override_data {
  target = data.aws_caller_identity.current
  values = { account_id = "123456789012" }
}
override_data {
  target          = data.aws_route53_zone.erp_public[0]
  override_during = plan
  values          = { zone_id = "Z123ABC", name = "example.com.", private_zone = false }
}
override_resource {
  target          = aws_acm_certificate.erp[0]
  override_during = plan
  values = {
    arn = "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012"
    domain_validation_options = [{
      domain_name           = "erp.example.com"
      resource_record_name  = "_validation.erp.example.com."
      resource_record_type  = "CNAME"
      resource_record_value = "_token.acm-validations.aws."
    }]
  }
}
override_resource {
  target          = aws_acm_certificate_validation.erp[0]
  override_during = plan
  values          = { certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012" }
}
override_resource {
  target          = aws_acm_certificate.external_erp[0]
  override_during = plan
  values = {
    arn = "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012"
    domain_validation_options = [{
      domain_name           = "erp.example.com"
      resource_record_name  = "_validation.erp.example.com."
      resource_record_type  = "CNAME"
      resource_record_value = "_token.acm-validations.aws."
    }]
  }
}
override_resource {
  target          = aws_acm_certificate_validation.external_erp[0]
  override_during = plan
  values          = { certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012" }
}

run "external_dns_cert_can_be_requested_without_cutover" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables { external_erp_certificate_domain = "erp.example.com" }
  assert {
    condition     = length(aws_acm_certificate.external_erp) == 1 && length(aws_lb_listener.https) == 0 && one(aws_lb_listener.http.default_action).type == "forward" && output.external_erp_certificate_validation_records[0].type == "CNAME"
    error_message = "Pedir el certificado no debe interrumpir HTTP mientras espera la validación."
  }
}

run "external_dns_https_uses_validated_certificate" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    external_erp_certificate_domain = "erp.example.com"
    external_erp_https_enabled      = true
  }
  assert {
    condition     = aws_lb_listener.https[0].certificate_arn == aws_acm_certificate_validation.external_erp[0].certificate_arn && one(aws_lb_listener.http.default_action).type == "redirect" && output.erp_public_url == "https://erp.example.com"
    error_message = "HTTPS debe usar el certificado validado y redirigir HTTP al dominio elegido."
  }
}

run "managed_tls_disabled_by_default" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables { enable_managed_erp_tls = false }
  assert {
    condition     = length(aws_acm_certificate.erp) == 0 && length(aws_route53_record.erp) == 0 && !output.erp_managed_tls_enabled
    error_message = "El modo desactivado no debe crear DNS ni certificados."
  }
}

run "managed_tls_uses_dns_validation_and_alb" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    enable_managed_erp_tls = true
    erp_dns_name           = "erp.example.com"
    erp_route53_zone_id    = "Z123ABC"
  }
  assert {
    condition = (
      aws_acm_certificate.erp[0].validation_method == "DNS" &&
      aws_route53_record.erp_certificate_validation[0].type == "CNAME" &&
      aws_route53_record.erp[0].type == "A" &&
      aws_lb_listener.https[0].protocol == "HTTPS" &&
      one(aws_lb_listener.http.default_action).type == "redirect" &&
      output.erp_public_url == "https://erp.example.com"
    )
    error_message = "El DNS, certificado y listeners deben publicar el ERP mediante HTTPS."
  }
}

run "rejects_hostname_outside_zone" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    enable_managed_erp_tls = true
    erp_dns_name           = "erp.other.com"
    erp_route53_zone_id    = "Z123ABC"
  }
  expect_failures = [aws_acm_certificate.erp[0]]
}

run "rejects_incomplete_tls_configuration" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables { enable_managed_erp_tls = true }
  expect_failures = [var.enable_managed_erp_tls]
}

run "rejects_direct_s2s_bypass_of_alb" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    enable_managed_erp_tls   = true
    erp_dns_name             = "erp.example.com"
    erp_route53_zone_id      = "Z123ABC"
    enable_intercloud_vpn    = true
    azure_gateway_public_ips = ["198.51.100.10", "198.51.100.11"]
  }
  expect_failures = [var.enable_managed_erp_tls]
}
