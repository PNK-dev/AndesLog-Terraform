mock_provider "azurerm" {}
mock_provider "random" {}

variables {
  subscription_id              = "00000000-0000-0000-0000-000000000001"
  create_files_storage_account = true
  # Keep the active lab's runtime tfvars from changing these isolated cases.
  enable_tailscale_router     = false
  enable_tailscale_files_test = false
}

run "no_endpoints_no_security_groups" {
  command = plan
  variables {
    enable_remote_access   = false
    enable_erp_integration = false
  }
  assert {
    condition = (
      length(azurerm_network_security_group.files_primary) == 0 &&
      length(azurerm_network_security_group.files_dr) == 0 &&
      length(azurerm_network_security_group.erp_events) == 0 &&
      length(azurerm_network_security_rule.files_smb) == 0
    )
    error_message = "No deben crearse NSG o reglas para endpoints deshabilitados."
  }
}

run "private_files_and_events_are_restricted" {
  command = plan
  variables {
    enable_remote_access    = true
    enable_files_dr_replica = true
    enable_erp_integration  = true
    enable_intercloud_vpn   = false
  }
  assert {
    condition = (
      azurerm_subnet.private.private_endpoint_network_policies == "NetworkSecurityGroupEnabled" &&
      azurerm_subnet.files_dr_private_endpoints[0].private_endpoint_network_policies == "NetworkSecurityGroupEnabled" &&
      azurerm_subnet.erp_private_endpoints[0].private_endpoint_network_policies == "NetworkSecurityGroupEnabled" &&
      length(azurerm_subnet_network_security_group_association.files_primary) == 1 &&
      length(azurerm_subnet_network_security_group_association.files_dr) == 1 &&
      length(azurerm_subnet_network_security_group_association.erp_events) == 1
    )
    error_message = "Los NSG deben asociarse y las políticas aplicarse a los tres Private Endpoints."
  }
  assert {
    condition = alltrue([
      for key, rule in azurerm_network_security_rule.files_smb :
      rule.access == "Allow" && rule.protocol == "Tcp" && rule.destination_port_range == "445" &&
      toset(rule.source_address_prefixes) == toset(["172.30.60.0/24", "172.30.61.0/24"]) &&
      rule.priority < azurerm_network_security_rule.files_deny_other_inbound[key].priority
    ])
    error_message = "SMB solo debe permitirse desde los pools P2S antes de la denegación explícita."
  }
  assert {
    condition = (
      length(azurerm_network_security_rule.files_sync_https) == 2 &&
      alltrue([for key, rule in azurerm_network_security_rule.files_sync_https :
        rule.access == "Allow" && rule.source_address_prefix == "10.30.0.0/27" &&
        rule.destination_port_range == "443" && rule.priority < azurerm_network_security_rule.files_deny_other_inbound[key].priority
      ]) &&
      alltrue([for _, rule in azurerm_network_security_rule.files_deny_other_inbound : rule.access == "Deny" && rule.source_address_prefix == "*"])
    )
    error_message = "La sincronización solo debe usar HTTPS desde la subred Function y denegar otras conexiones entrantes."
  }
  assert {
    condition = (
      azurerm_network_security_rule.erp_events_https[0].source_address_prefix == "10.30.0.0/27" &&
      azurerm_network_security_rule.erp_events_https[0].destination_port_range == "443" &&
      azurerm_network_security_rule.erp_events_vpn_https[0].source_address_prefix == "172.30.60.0/24" &&
      azurerm_network_security_rule.erp_events_vpn_https[0].destination_port_range == "443" &&
      azurerm_network_security_rule.erp_events_vpn_https[0].priority < azurerm_network_security_rule.erp_events_deny_other_inbound[0].priority &&
      azurerm_network_security_rule.erp_events_deny_other_inbound[0].access == "Deny" &&
      azurerm_network_security_rule.erp_events_https[0].priority < azurerm_network_security_rule.erp_events_vpn_https[0].priority &&
      length(azurerm_private_dns_zone_virtual_network_link.erp_blob_vpn) == 1 &&
      azurerm_private_dns_zone_virtual_network_link.erp_blob_vpn[0].resolution_policy == "NxDomainRedirect" &&
      azurerm_virtual_network_peering.files_primary_to_erp[0].allow_gateway_transit &&
      azurerm_virtual_network_peering.erp_to_files_primary[0].use_remote_gateways
    )
    error_message = "Blob debe admitir HTTPS limitado desde Function y pool P2S, con DNS privado y tránsito del gateway hacia la VNet de integración."
  }
}

run "intercloud_vpc_can_use_smb_when_enabled" {
  command = plan
  variables {
    enable_remote_access    = true
    enable_files_dr_replica = false
    enable_erp_integration  = false
    enable_intercloud_vpn   = true
  }
  assert {
    condition = (
      contains(azurerm_network_security_rule.files_smb["primary"].source_address_prefixes, "10.10.0.0/16") &&
      length(azurerm_network_security_rule.files_sync_https) == 0 &&
      length(azurerm_network_security_group.files_dr) == 0
    )
    error_message = "La VPC se permite solo con VPN intercloud habilitada; no se abren reglas de sincronización sin réplica."
  }
}

run "builtin_blob_role_remains_available_when_explicit" {
  command = plan
  variables {
    enable_remote_access               = false
    enable_erp_integration             = true
    erp_ingest_restricted_role_enabled = false
  }
  assert {
    condition = (
      length(azurerm_role_definition.erp_ingest_blob) == 0 &&
      length(azurerm_network_security_rule.erp_events_vpn_https) == 0 &&
      length(azurerm_private_dns_zone_virtual_network_link.erp_blob_vpn) == 0 &&
      azurerm_role_assignment.erp_ingest_events[0].role_definition_name == "Storage Blob Data Contributor" &&
      !output.erp_ingest_restricted_role_enabled
    )
    error_message = "El rol existente debe mantenerse hasta que se seleccione y pruebe el rol restringido."
  }
}

run "restricted_blob_role_omits_delete_by_default" {
  command = plan
  variables {
    enable_remote_access   = false
    enable_erp_integration = true
  }
  override_resource {
    target          = azurerm_role_definition.erp_ingest_blob[0]
    override_during = plan
    values = {
      role_definition_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/test/providers/Microsoft.Authorization/roleDefinitions/00000000-0000-0000-0000-000000000010"
    }
  }
  assert {
    condition = (
      length(azurerm_role_definition.erp_ingest_blob) == 1 &&
      toset(one(azurerm_role_definition.erp_ingest_blob[0].permissions).data_actions) == toset([
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read",
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/write",
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/add/action",
      ]) &&
      toset(one(azurerm_role_definition.erp_ingest_blob[0].permissions).actions) == toset(["Microsoft.Storage/storageAccounts/blobServices/containers/read"]) &&
      azurerm_role_assignment.erp_ingest_events[0].role_definition_id == azurerm_role_definition.erp_ingest_blob[0].role_definition_resource_id &&
      output.erp_ingest_restricted_role_enabled
    )
    error_message = "El rol restringido debe habilitar lectura/escritura sin conceder acciones de borrado."
  }
}
