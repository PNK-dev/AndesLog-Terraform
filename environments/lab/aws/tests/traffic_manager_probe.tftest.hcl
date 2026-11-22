mock_provider "aws" {
  alias = "primary"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}
mock_provider "aws" { alias = "secondary" }
mock_provider "random" {}

variables {
  external_erp_certificate_domain = ""
  external_erp_https_enabled      = false
  enable_traffic_manager_probe    = false
}

override_data {
  target = data.aws_availability_zones.available
  values = { names = ["us-east-1a", "us-east-1b"], zone_ids = ["use1-az1", "use1-az2"] }
}

run "probe_disabled_by_default" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  assert {
    condition = (
      length(aws_lb_listener.traffic_manager_probe) == 0 &&
      length(aws_vpc_security_group_ingress_rule.traffic_manager_probe) == 0
    )
    error_message = "La sonda no debe exponer un puerto sin ser habilitada."
  }
}

run "probe_requires_https" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    enable_traffic_manager_probe   = true
    traffic_manager_probe_hostname = "erp.example.com"
  }
  expect_failures = [var.enable_traffic_manager_probe]
}

run "probe_only_forwards_readiness_get" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    enable_traffic_manager_probe    = true
    traffic_manager_probe_hostname  = "erp.example.com"
    external_erp_certificate_domain = "erp.example.com"
    external_erp_https_enabled      = true
  }
  assert {
    condition = (
      aws_lb_listener.traffic_manager_probe[0].port == 8443 &&
      aws_lb_listener.traffic_manager_probe[0].protocol == "HTTPS" &&
      aws_lb_listener.traffic_manager_probe[0].default_action[0].fixed_response[0].status_code == "404" &&
      aws_vpc_security_group_ingress_rule.traffic_manager_probe[0].from_port == 8443 &&
      aws_vpc_security_group_ingress_rule.traffic_manager_probe[0].to_port == 8443 &&
      length(aws_lb_listener_rule.traffic_manager_probe_ready[0].condition) == 3
    )
    error_message = "El puerto de prueba solo debe encaminar la comprobación GET y devolver 404 al resto."
  }
}
