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
  enable_tailscale_router         = false
  enable_tailscale_files_test     = false
  enable_intercloud_vpn           = false
  alb_certificate_arn             = ""
}

override_data {
  target = data.aws_availability_zones.available
  values = { names = ["us-east-1a", "us-east-1b"], zone_ids = ["use1-az1", "use1-az2"] }
}
override_data {
  target = data.aws_ec2_managed_prefix_list.cloudfront[0]
  values = { id = "pl-cloudfront" }
}
override_data {
  target = data.aws_cloudfront_cache_policy.disabled[0]
  values = { id = "cache-disabled" }
}
override_data {
  target = data.aws_cloudfront_origin_request_policy.viewer[0]
  values = { id = "all-viewer-and-cloudfront" }
}
override_resource {
  target          = random_password.cloudfront_origin[0]
  override_during = plan
  values          = { result = "localtestoriginsecret123" }
}
override_resource {
  target = aws_lb.web
  values = { dns_name = "example.us-east-1.elb.amazonaws.com" }
}
override_resource {
  target          = aws_cloudfront_distribution.erp[0]
  override_during = plan
  values          = { domain_name = "d123.cloudfront.net" }
}

run "cloudfront_is_optional" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables { enable_cloudfront = false }
  assert {
    condition     = length(aws_cloudfront_distribution.erp) == 0 && aws_vpc_security_group_ingress_rule.alb_http.cidr_ipv4 == var.alb_ingress_cidr
    error_message = "El modo existente debe permanecer disponible cuando CloudFront está deshabilitado."
  }
}

run "cloudfront_secures_the_viewer_and_restricts_the_origin" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables { enable_cloudfront = true }
  assert {
    condition = (
      aws_cloudfront_distribution.erp[0].default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https" &&
      data.aws_cloudfront_cache_policy.disabled[0].name == "Managed-CachingDisabled" &&
      data.aws_cloudfront_origin_request_policy.viewer[0].name == "Managed-AllViewerAndCloudFrontHeaders-2022-06" &&
      data.aws_cloudfront_response_headers_policy.security[0].name == "Managed-SecurityHeadersPolicy" &&
      contains(aws_cloudfront_distribution.erp[0].default_cache_behavior[0].allowed_methods, "POST") &&
      one(aws_cloudfront_distribution.erp[0].origin).custom_origin_config[0].origin_protocol_policy == "http-only" &&
      aws_vpc_security_group_ingress_rule.alb_http.prefix_list_id == "pl-cloudfront" &&
      aws_vpc_security_group_ingress_rule.alb_http.cidr_ipv4 == null &&
      aws_lb_listener.http.default_action[0].type == "fixed-response" &&
      aws_lb_listener_rule.cloudfront_origin[0].action[0].type == "forward" &&
      nonsensitive(one(one(aws_cloudfront_distribution.erp[0].origin).custom_header).value) ==
      nonsensitive(one(one(aws_lb_listener_rule.cloudfront_origin[0].condition).http_header[0].values)) &&
      output.erp_public_url == "https://d123.cloudfront.net"
    )
    error_message = "CloudFront debe servir HTTPS, evitar caché de sesiones y restringir el origen."
  }
}

run "cloudfront_rejects_unsupported_direct_vpn" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    enable_cloudfront        = true
    enable_intercloud_vpn    = true
    azure_gateway_public_ips = ["198.51.100.10", "198.51.100.11"]
  }
  expect_failures = [var.enable_cloudfront]
}
