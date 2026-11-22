# Private Endpoint policies must be enabled on each subnet for these NSGs to
# filter traffic to the endpoint NICs. Keep GatewaySubnet and DNS Resolver
# subnets separate; this policy covers only the three application endpoints.
resource "azurerm_network_security_group" "files_primary" {
  count               = var.enable_remote_access ? 1 : 0
  name                = "${local.prefix}-files-primary-nsg"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  tags                = merge(local.common_tags, { Purpose = "corporate-files-network-policy" })
}

resource "azurerm_network_security_group" "files_dr" {
  count               = local.files_dr_enabled ? 1 : 0
  name                = "${local.prefix}-files-dr-nsg"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.azure_files_dr_location
  tags                = merge(local.common_tags, { Purpose = "corporate-files-dr-network-policy" })
}

locals {
  files_endpoint_nsgs = merge(
    var.enable_remote_access ? {
      primary = { name = azurerm_network_security_group.files_primary[0].name, subnet = "10.20.11.0/24" }
    } : {},
    local.files_dr_enabled ? {
      secondary = { name = azurerm_network_security_group.files_dr[0].name, subnet = "10.22.11.0/24" }
    } : {}
  )

  # Both pools remain allowed across regional gateway activation/deactivation;
  # an absent gateway does not create a route or authenticate any clients.
  files_smb_sources = distinct(concat(
    [var.vpn_client_address_pool, var.azure_files_dr_vpn_client_address_pool],
    var.enable_intercloud_vpn ? [var.aws_vpc_cidr] : []
  ))
}

resource "azurerm_network_security_rule" "files_smb" {
  for_each                    = local.files_endpoint_nsgs
  name                        = "allow-smb-from-vpn"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "445"
  source_address_prefixes     = local.files_smb_sources
  destination_address_prefix  = each.value.subnet
  resource_group_name         = azurerm_resource_group.main.name
  network_security_group_name = each.value.name
  description                 = "SMB desde clientes VPN y, si se habilita, la VPC AWS."
}

resource "azurerm_network_security_rule" "files_sync_https" {
  for_each                    = local.files_dr_sync_enabled ? local.files_endpoint_nsgs : {}
  name                        = "allow-sync-https"
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "443"
  source_address_prefix       = "10.30.0.0/27"
  destination_address_prefix  = each.value.subnet
  resource_group_name         = azurerm_resource_group.main.name
  network_security_group_name = each.value.name
  description                 = "FileREST de la Function de copia a Azure Files."
}

# Override Azure's default AllowVnetInBound after the narrowly scoped allows.
resource "azurerm_network_security_rule" "files_deny_other_inbound" {
  for_each                    = local.files_endpoint_nsgs
  name                        = "deny-other-inbound"
  priority                    = 4096
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = "*"
  destination_address_prefix  = each.value.subnet
  resource_group_name         = azurerm_resource_group.main.name
  network_security_group_name = each.value.name
  description                 = "Deniega otros accesos entrantes al endpoint de archivos."
}

resource "azurerm_subnet_network_security_group_association" "files_primary" {
  count                     = var.enable_remote_access ? 1 : 0
  subnet_id                 = azurerm_subnet.private.id
  network_security_group_id = azurerm_network_security_group.files_primary[0].id
  depends_on = [
    azurerm_network_security_rule.files_smb,
    azurerm_network_security_rule.files_sync_https,
    azurerm_network_security_rule.files_deny_other_inbound,
  ]
}

resource "azurerm_subnet_network_security_group_association" "files_dr" {
  count                     = local.files_dr_enabled ? 1 : 0
  subnet_id                 = azurerm_subnet.files_dr_private_endpoints[0].id
  network_security_group_id = azurerm_network_security_group.files_dr[0].id
  depends_on = [
    azurerm_network_security_rule.files_smb,
    azurerm_network_security_rule.files_sync_https,
    azurerm_network_security_rule.files_deny_other_inbound,
  ]
}

resource "azurerm_network_security_group" "erp_events" {
  count               = var.enable_erp_integration ? 1 : 0
  name                = "${local.prefix}-erp-events-nsg"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.backup_function_location
  tags                = merge(local.common_tags, { Purpose = "erp-events-network-policy" })
}

resource "azurerm_network_security_rule" "erp_events_https" {
  count                       = var.enable_erp_integration ? 1 : 0
  name                        = "allow-function-https"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "443"
  source_address_prefix       = "10.30.0.0/27"
  destination_address_prefix  = "10.30.1.0/27"
  resource_group_name         = azurerm_resource_group.main.name
  network_security_group_name = azurerm_network_security_group.erp_events[0].name
  description                 = "HTTPS desde la Function al Blob privado de eventos."
}

resource "azurerm_network_security_rule" "erp_events_vpn_https" {
  count                       = local.erp_p2s_access_enabled ? 1 : 0
  name                        = "allow-p2s-vpn-https"
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "443"
  source_address_prefix       = var.vpn_client_address_pool
  destination_address_prefix  = azurerm_subnet.erp_private_endpoints[0].address_prefixes[0]
  resource_group_name         = azurerm_resource_group.main.name
  network_security_group_name = azurerm_network_security_group.erp_events[0].name
  description                 = "HTTPS desde clientes P2S autenticados al subnet privado del archivo de eventos."
}

resource "azurerm_network_security_rule" "erp_events_deny_other_inbound" {
  count                       = var.enable_erp_integration ? 1 : 0
  name                        = "deny-other-inbound"
  priority                    = 4096
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = "*"
  destination_address_prefix  = "10.30.1.0/27"
  resource_group_name         = azurerm_resource_group.main.name
  network_security_group_name = azurerm_network_security_group.erp_events[0].name
  description                 = "Deniega otros accesos entrantes al Blob privado de eventos."
}

resource "azurerm_subnet_network_security_group_association" "erp_events" {
  count                     = var.enable_erp_integration ? 1 : 0
  subnet_id                 = azurerm_subnet.erp_private_endpoints[0].id
  network_security_group_id = azurerm_network_security_group.erp_events[0].id
  depends_on = [
    azurerm_network_security_rule.erp_events_https,
    azurerm_network_security_rule.erp_events_vpn_https,
    azurerm_network_security_rule.erp_events_deny_other_inbound,
  ]
}
