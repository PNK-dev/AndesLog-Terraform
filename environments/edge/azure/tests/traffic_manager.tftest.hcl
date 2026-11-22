mock_provider "azurerm" {}

variables {
  subscription_id      = "00000000-0000-0000-0000-000000000001"
  traffic_manager_name = "andeslog-test-example"
  erp_hostname         = "erp.example.com"
  primary_alb_hostname = "primary-123.us-east-1.elb.amazonaws.com"
}

run "primary_only_is_safe_by_default" {
  command = plan
  assert {
    condition = (
      azurerm_traffic_manager_external_endpoint.primary.enabled &&
      !azurerm_traffic_manager_external_endpoint.primary.always_serve_enabled &&
      length(azurerm_traffic_manager_external_endpoint.recovery) == 0 &&
      output.active_region_mode == "primary"
    )
    error_message = "La entrada normal debe incluir solo el primario monitoreado."
  }
  assert {
    condition = (
      azurerm_traffic_manager_profile.erp.dns_config[0].ttl == 30 &&
      azurerm_traffic_manager_profile.erp.monitor_config[0].protocol == "HTTPS" &&
      azurerm_traffic_manager_profile.erp.monitor_config[0].port == 8443 &&
      azurerm_traffic_manager_profile.erp.monitor_config[0].path == "/api/health/ready" &&
      azurerm_traffic_manager_profile.erp.monitor_config[0].custom_header[0].value == "erp.example.com"
    )
    error_message = "La supervisión debe comprobar la preparación real con HTTPS y el host del ERP."
  }
}

run "recovery_without_fencing_is_rejected" {
  command = plan
  variables {
    recovery_alb_hostname    = "recovery-123.us-west-2.elb.amazonaws.com"
    recovery_mode            = true
    primary_writer_isolated  = false
    recovery_writer_verified = true
  }
  expect_failures = [var.recovery_mode]
}

run "recovery_without_a_writer_is_rejected" {
  command = plan
  variables {
    recovery_alb_hostname    = "recovery-123.us-west-2.elb.amazonaws.com"
    recovery_mode            = true
    primary_writer_isolated  = true
    recovery_writer_verified = false
  }
  expect_failures = [var.recovery_mode]
}

run "recovery_is_exclusive" {
  command = plan
  variables {
    recovery_alb_hostname    = "recovery-123.us-west-2.elb.amazonaws.com"
    recovery_mode            = true
    primary_writer_isolated  = true
    recovery_writer_verified = true
  }
  assert {
    condition = (
      !azurerm_traffic_manager_external_endpoint.primary.enabled &&
      azurerm_traffic_manager_external_endpoint.recovery[0].enabled &&
      output.active_region_mode == "recovery"
    )
    error_message = "La recuperación no debe volver automáticamente al primario anterior."
  }
}

run "invalid_primary_target_is_rejected" {
  command = plan
  variables {
    primary_alb_hostname = "https://erp.example.com/path"
  }
  expect_failures = [var.primary_alb_hostname]
}
