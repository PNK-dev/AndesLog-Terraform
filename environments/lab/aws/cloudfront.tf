# HTTPS ends at CloudFront. The CloudFront-to-ALB hop is HTTP in this lab.
data "aws_ec2_managed_prefix_list" "cloudfront" {
  count = var.enable_cloudfront ? 1 : 0
  name  = "com.amazonaws.global.cloudfront.origin-facing"
}

data "aws_cloudfront_cache_policy" "disabled" {
  count = var.enable_cloudfront ? 1 : 0
  name  = "Managed-CachingDisabled"
}

# Preserve Host, Referer and cookies for Flask-WTF; include the CloudFront
# viewer protocol because ALB's X-Forwarded-Proto describes the origin hop.
data "aws_cloudfront_origin_request_policy" "viewer" {
  count = var.enable_cloudfront ? 1 : 0
  name  = "Managed-AllViewerAndCloudFrontHeaders-2022-06"
}

data "aws_cloudfront_response_headers_policy" "security" {
  count = var.enable_cloudfront ? 1 : 0
  name  = "Managed-SecurityHeadersPolicy"
}

resource "random_password" "cloudfront_origin" {
  count   = var.enable_cloudfront ? 1 : 0
  length  = 48
  special = false
}

resource "aws_lb_listener_rule" "cloudfront_origin" {
  count        = var.enable_cloudfront ? 1 : 0
  listener_arn = aws_lb_listener.http.arn
  priority     = 100
  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
  condition {
    http_header {
      http_header_name = "X-Andeslog-Origin-Verify"
      values           = [random_password.cloudfront_origin[0].result]
    }
  }
}

resource "aws_cloudfront_distribution" "erp" {
  count               = var.enable_cloudfront ? 1 : 0
  enabled             = true
  is_ipv6_enabled     = true
  wait_for_deployment = true
  comment             = "AndesLog ERP HTTPS"

  origin {
    domain_name = aws_lb.web.dns_name
    origin_id   = "andeslog-alb"
    custom_header {
      name  = "X-Andeslog-Origin-Verify"
      value = random_password.cloudfront_origin[0].result
    }
    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "http-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }
  default_cache_behavior {
    target_origin_id           = "andeslog-alb"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods             = ["GET", "HEAD"]
    cache_policy_id            = data.aws_cloudfront_cache_policy.disabled[0].id
    origin_request_policy_id   = data.aws_cloudfront_origin_request_policy.viewer[0].id
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security[0].id
    compress                   = true
  }
  restrictions {
    geo_restriction { restriction_type = "none" }
  }
  viewer_certificate { cloudfront_default_certificate = true }
  tags       = merge(local.common_tags, { Name = "${local.prefix}-erp-cloudfront" })
  depends_on = [aws_lb_listener_rule.cloudfront_origin]
}
