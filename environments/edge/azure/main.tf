provider "azurerm" {
  subscription_id                 = var.subscription_id
  resource_provider_registrations = "none"
  features {}
}

resource "azurerm_resource_group" "edge" {
  name     = var.resource_group_name
  location = var.resource_group_location
  tags     = { Project = "AndesLog", Purpose = "persistent-dns-entry" }
}

resource "azurerm_traffic_manager_profile" "erp" {
  name                   = var.traffic_manager_name
  resource_group_name    = azurerm_resource_group.edge.name
  traffic_routing_method = "Priority"
  profile_status         = "Enabled"
  tags                   = { Project = "AndesLog", Purpose = "persistent-dns-entry" }

  dns_config {
    relative_name = var.traffic_manager_name
    ttl           = 30
  }

  # Only the dedicated health listener is exposed to the Internet. It checks
  # application/database readiness; it cannot forward general ERP requests.
  monitor_config {
    protocol                     = "HTTPS"
    port                         = 8443
    path                         = "/api/health/ready"
    interval_in_seconds          = 30
    timeout_in_seconds           = 10
    tolerated_number_of_failures = 3
    expected_status_code_ranges  = ["200-200"]

    custom_header {
      name  = "Host"
      value = var.erp_hostname
    }
  }
}

# Exclude a recovered primary while the regional copy is promoted. DNS health
# alone cannot fence a previous PostgreSQL writer or protect against split brain.
resource "azurerm_traffic_manager_external_endpoint" "primary" {
  name                 = "aws-primary"
  profile_id           = azurerm_traffic_manager_profile.erp.id
  target               = var.primary_alb_hostname
  priority             = 1
  enabled              = !var.recovery_mode
  always_serve_enabled = false
}

resource "azurerm_traffic_manager_external_endpoint" "recovery" {
  count                = var.recovery_alb_hostname == "" ? 0 : 1
  name                 = "aws-recovery"
  profile_id           = azurerm_traffic_manager_profile.erp.id
  target               = var.recovery_alb_hostname
  priority             = 2
  enabled              = var.recovery_mode
  always_serve_enabled = false
}

output "traffic_manager_fqdn" {
  description = "Destino estable para el CNAME externo del ERP."
  value       = azurerm_traffic_manager_profile.erp.fqdn
}

output "external_cname" {
  description = "Registro que debe mantener el administrador DNS."
  value = {
    name   = var.erp_hostname
    type   = "CNAME"
    target = azurerm_traffic_manager_profile.erp.fqdn
  }
}

output "active_region_mode" {
  value = var.recovery_mode ? "recovery" : "primary"
}

output "edge_settings" {
  description = "Configuración no secreta para sincronizar la entrada desde otro clon."
  value = {
    subscription_id         = var.subscription_id
    resource_group_name     = var.resource_group_name
    resource_group_location = var.resource_group_location
    traffic_manager_name    = var.traffic_manager_name
    erp_hostname            = var.erp_hostname
    primary_alb_hostname    = var.primary_alb_hostname
    recovery_alb_hostname   = var.recovery_alb_hostname
    recovery_mode           = var.recovery_mode
  }
}
