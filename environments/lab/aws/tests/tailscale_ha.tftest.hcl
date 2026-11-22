mock_provider "aws" {
  alias = "primary"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}
mock_provider "aws" { alias = "secondary" }
mock_provider "random" {}
mock_provider "archive" {}

variables {
  external_erp_certificate_domain = ""
  external_erp_https_enabled      = false
  enable_traffic_manager_probe    = false
  enable_tailscale_router         = true
  enable_tailscale_ha             = true
  enable_rds_backup_replication   = false
  enable_tailscale_files_test     = true
  tailscale_ha_routers_verified   = false
  tailscale_ha_controller_enabled = true
  tailscale_files_private_ip      = "10.20.11.4"
  enable_intercloud_vpn           = false
  notification_email              = ""
}

override_data {
  target = data.aws_availability_zones.available
  values = { names = ["us-east-1a", "us-east-1b"], zone_ids = ["use1-az1", "use1-az2"] }
}

override_data {
  target = data.aws_partition.tailscale_profile[0]
  values = { partition = "aws" }
}

run "activation_requires_verified_routers" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random, archive = archive }
  variables { activate_tailscale_ha_routes = true }
  expect_failures = [var.activate_tailscale_ha_routes]
}

run "ha_routes_and_controller_are_staged" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random, archive = archive }
  variables {
    activate_tailscale_ha_routes  = true
    tailscale_ha_routers_verified = true
    tailscale_ha_lambda_role_arn  = "arn:aws:iam::123456789012:role/LabRole"
  }
  override_resource {
    target          = aws_route_table.tailscale_ha["app-a"]
    override_during = plan
    values          = { id = "rtb-aaaaaaaa", arn = "arn:aws:ec2:us-east-1:123456789012:route-table/rtb-aaaaaaaa" }
  }
  override_resource {
    target          = aws_route_table.tailscale_ha["app-b"]
    override_during = plan
    values          = { id = "rtb-bbbbbbbb", arn = "arn:aws:ec2:us-east-1:123456789012:route-table/rtb-bbbbbbbb" }
  }
  assert {
    condition = (
      length(aws_route_table.tailscale_ha) == 2 &&
      length(aws_route.tailscale_ha_files) == 2 &&
      aws_route.tailscale_ha_files["app-a"].destination_cidr_block == "10.20.11.4/32" &&
      aws_route.tailscale_ha_files["app-b"].destination_cidr_block == "10.20.11.4/32" &&
      aws_route_table_association.private["app-a"].route_table_id == "rtb-aaaaaaaa" &&
      aws_route_table_association.private["app-b"].route_table_id == "rtb-bbbbbbbb"
    )
    error_message = "Ambas subredes necesitan una ruta acotada y una tabla HA propia."
  }
  assert {
    condition = (
      aws_lambda_function.tailscale_ha[0].reserved_concurrent_executions == 1 &&
      aws_lambda_function.tailscale_ha[0].timeout == 55 &&
      aws_lambda_function.tailscale_ha[0].memory_size == 256 &&
      aws_cloudwatch_event_rule.tailscale_ha[0].state == "ENABLED" &&
      aws_cloudwatch_metric_alarm.tailscale_ha_degraded[0].treat_missing_data == "breaching" &&
      aws_cloudwatch_metric_alarm.tailscale_ha_route_error[0].threshold == 1
    )
    error_message = "El controlador debe evitar carreras y avisar por pérdida de salud o rutas."
  }
}
