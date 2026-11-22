mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id              = "00000000-0000-0000-0000-000000000001"
  create_files_storage_account = true
  enable_tailscale_router      = false
  enable_tailscale_files_test  = false
  enable_tailscale_ha          = false
}

run "router_disabled_by_default" {
  command = plan
  assert {
    condition     = length(azurerm_linux_virtual_machine.tailscale_router) == 0
    error_message = "El router experimental debe estar deshabilitado por defecto."
  }
}

run "staging_has_no_public_ingress" {
  command = plan
  variables {
    enable_tailscale_router         = true
    tailscale_router_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICzB9jNrEHAx42nsMry0fRYO80BbZutgE2W3DTlxZqwy mock"
  }
  assert {
    condition = (
      azurerm_network_interface.tailscale_router[0].ip_forwarding_enabled &&
      azurerm_network_interface.tailscale_router[0].ip_configuration[0].private_ip_address == "10.20.30.4" &&
      one(azurerm_network_security_group.tailscale_router[0].security_rule).access == "Deny" &&
      one(azurerm_network_security_group.tailscale_router[0].security_rule).direction == "Inbound" &&
      !strcontains(base64decode(azurerm_linux_virtual_machine.tailscale_router[0].custom_data), "tskey-")
    )
    error_message = "La prueba debe habilitar forwarding sin guardar claves ni aceptar entrada publica."
  }
}

run "scoped_files_rule" {
  command = plan
  variables {
    enable_tailscale_router         = true
    enable_tailscale_files_test     = true
    enable_remote_access            = true
    tailscale_files_private_ip      = "10.20.11.4"
    tailscale_router_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICzB9jNrEHAx42nsMry0fRYO80BbZutgE2W3DTlxZqwy mock"
  }
  assert {
    condition = (
      azurerm_network_security_rule.files_from_tailscale_test[0].source_address_prefix == "10.20.30.4/32" &&
      azurerm_network_security_rule.files_from_tailscale_test[0].destination_address_prefix == "10.20.11.4/32" &&
      azurerm_network_security_rule.files_from_tailscale_test[0].destination_port_range == "445"
    )
    error_message = "Azure Files debe permitir solo el router y el puerto SMB de prueba."
  }
}

run "ha_stages_two_zonal_routers_and_keeps_existing" {
  command = plan
  variables {
    enable_tailscale_router         = true
    enable_tailscale_files_test     = true
    enable_tailscale_ha             = true
    enable_remote_access            = true
    tailscale_files_private_ip      = "10.20.11.4"
    tailscale_router_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICzB9jNrEHAx42nsMry0fRYO80BbZutgE2W3DTlxZqwy mock"
  }
  assert {
    condition = (
      length(azurerm_linux_virtual_machine.tailscale_router) == 3 &&
      azurerm_linux_virtual_machine.tailscale_router[1].zone == "1" &&
      azurerm_linux_virtual_machine.tailscale_router[2].zone == "2" &&
      azurerm_network_interface.tailscale_router[1].ip_configuration[0].private_ip_address == "10.20.30.5" &&
      azurerm_network_interface.tailscale_router[2].ip_configuration[0].private_ip_address == "10.20.30.6" &&
      length(azurerm_virtual_machine_extension.tailscale_files_test) == 3 &&
      length(azurerm_network_security_rule.files_from_tailscale_ha) == 2
    )
    error_message = "Azure debe conservar el router anterior y preparar dos routers en zonas distintas."
  }
}
