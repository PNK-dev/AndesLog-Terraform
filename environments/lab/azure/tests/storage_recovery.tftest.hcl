mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id              = "00000000-0000-0000-0000-000000000001"
  create_files_storage_account = true
  enable_remote_access         = true
  enable_files_dr_replica      = true
  enable_erp_integration       = true
  adopt_retained_data          = false
}

run "files_endpoint_has_stable_address" {
  command = plan
  assert {
    condition = (
      one(azurerm_private_endpoint.files[0].ip_configuration).private_ip_address == "10.20.11.4" &&
      one(azurerm_private_endpoint.files[0].ip_configuration).subresource_name == "file" &&
      one(azurerm_private_endpoint.files[0].ip_configuration).member_name == "file"
    )
    error_message = "El endpoint Files debe solicitar su IP estable al subrecurso correcto."
  }
}

run "storage_access_controls_match_each_data_purpose" {
  command = plan

  assert {
    condition = (
      azurerm_storage_account.shared_files[0].public_network_access == "Disabled" &&
      azurerm_storage_account.shared_files[0].shared_access_key_enabled &&
      !azurerm_storage_account.shared_files[0].allow_nested_items_to_be_public &&
      azurerm_storage_account.files_dr[0].public_network_access == "Disabled" &&
      azurerm_storage_account.files_dr[0].shared_access_key_enabled &&
      !azurerm_storage_account.files_dr[0].allow_nested_items_to_be_public
    )
    error_message = "Azure Files primario y su réplica deben usar PE/red privada; Shared Key queda habilitada para SMB y no se publican elementos anidados."
  }

  assert {
    condition = (
      azurerm_storage_account.erp_events[0].public_network_access == "Disabled" &&
      !azurerm_storage_account.erp_events[0].shared_access_key_enabled &&
      azurerm_storage_account.erp_events[0].default_to_oauth_authentication &&
      !azurerm_storage_account.erp_events[0].local_user_enabled &&
      !azurerm_storage_account.erp_events[0].allow_nested_items_to_be_public &&
      azurerm_storage_container.erp_events[0].container_access_type == "private" &&
      toset(azurerm_private_endpoint.erp_events_blob[0].private_service_connection[0].subresource_names) == toset(["blob"])
    )
    error_message = "El archivo de eventos debe ser privado, accesible por OAuth a través de Private Endpoint y sin Shared Key ni usuarios locales."
  }

  assert {
    condition = (
      azurerm_storage_account.backups.public_network_access == "Enabled" &&
      !azurerm_storage_account.backups.shared_access_key_enabled &&
      azurerm_storage_account.backups.default_to_oauth_authentication &&
      !azurerm_storage_account.backups.local_user_enabled &&
      !azurerm_storage_account.backups.cross_tenant_replication_enabled &&
      !azurerm_storage_account.backups.allow_nested_items_to_be_public &&
      azurerm_storage_container.backups.container_access_type == "private"
    )
    error_message = "Los respaldos admiten la ruta de carga del operador, pero exigen OAuth; contenedor y elementos anidados permanecen privados y Shared Key está deshabilitada."
  }
}

run "reserved_azure_address_rejected" {
  command = plan
  variables {
    files_private_endpoint_ip = "10.20.11.3"
  }
  expect_failures = [var.files_private_endpoint_ip]
}

run "address_outside_subnet_rejected" {
  command = plan
  variables {
    files_private_endpoint_ip = "10.20.12.4"
  }
  expect_failures = [var.files_private_endpoint_ip]
}

run "mismatched_tailscale_address_rejected" {
  command = plan
  variables {
    enable_tailscale_router         = true
    enable_tailscale_files_test     = true
    tailscale_files_private_ip      = "10.20.11.7"
    tailscale_router_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICzB9jNrEHAx42nsMry0fRYO80BbZutgE2W3DTlxZqwy mock"
  }
  expect_failures = [azurerm_private_endpoint.files]
}
