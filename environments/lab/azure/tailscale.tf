variable "enable_tailscale_router" {
  type        = bool
  default     = false
  description = "Crea un router Tailscale experimental sin activar rutas intercloud."
}

variable "tailscale_router_ssh_public_key" {
  type        = string
  default     = ""
  description = "Clave publica SSH requerida por Azure para la VM; no se abre SSH desde Internet."
  validation {
    condition     = !var.enable_tailscale_router || can(regex("^ssh-(ed25519|rsa) ", var.tailscale_router_ssh_public_key))
    error_message = "El router Tailscale requiere una clave publica SSH valida."
  }
}

variable "enable_tailscale_files_test" {
  type        = bool
  default     = false
  description = "Permite solo la prueba SMB del router Tailscale al endpoint principal."
  validation {
    condition     = !var.enable_tailscale_files_test || (var.enable_tailscale_router && var.enable_remote_access)
    error_message = "La prueba SMB requiere el router y Azure Files privado."
  }
}

variable "enable_tailscale_ha" {
  type        = bool
  default     = false
  description = "Prepara dos routers adicionales en zonas distintas conservando el router actual."
  validation {
    condition     = !var.enable_tailscale_ha || (var.enable_tailscale_router && var.enable_tailscale_files_test)
    error_message = "La preparación HA requiere el router Tailscale y la prueba Files."
  }
}

variable "tailscale_files_private_ip" {
  type        = string
  default     = ""
  description = "IP privada comprobada del endpoint Azure Files para la prueba acotada."
  validation {
    condition     = !var.enable_tailscale_files_test || (startswith(var.tailscale_files_private_ip, "10.20.11.") && can(cidrhost("${var.tailscale_files_private_ip}/32", 0)))
    error_message = "La prueba SMB requiere una direccion IPv4 valida."
  }
}

resource "azurerm_subnet" "tailscale_router" {
  count                = var.enable_tailscale_router ? 1 : 0
  name                 = "snet-tailscale-router"
  resource_group_name  = azurerm_resource_group.main.name
  virtual_network_name = azurerm_virtual_network.main.name
  address_prefixes     = ["10.20.30.0/27"]
  # Academic lab fallback: the regional public IPv4 quota is already used by
  # Azure VPN Gateway. Production should provide explicit NAT egress instead.
  default_outbound_access_enabled = true
}

resource "azurerm_network_security_group" "tailscale_router" {
  count               = var.enable_tailscale_router ? 1 : 0
  name                = "${local.prefix}-tailscale-router-nsg"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  security_rule {
    name                       = "deny-inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
  tags = merge(local.common_tags, { Purpose = "tailscale-router-policy" })
}

resource "azurerm_network_interface" "tailscale_router" {
  count                 = var.enable_tailscale_router ? (var.enable_tailscale_ha ? 3 : 1) : 0
  name                  = "${local.prefix}-tailscale-router-nic${count.index == 0 ? "" : "-${count.index == 1 ? "b" : "c"}"}"
  resource_group_name   = azurerm_resource_group.main.name
  location              = azurerm_resource_group.main.location
  ip_forwarding_enabled = true
  # The router must resolve package repositories during first boot, before
  # the VNet's private DNS resolver is necessarily ready.
  dns_servers = ["168.63.129.16"]
  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.tailscale_router[0].id
    private_ip_address_allocation = "Static"
    private_ip_address            = cidrhost("10.20.30.0/27", 4 + count.index)
  }
  tags = merge(local.common_tags, { Purpose = "tailscale-staging-router" })
}

resource "azurerm_network_interface_security_group_association" "tailscale_router" {
  count                     = var.enable_tailscale_router ? (var.enable_tailscale_ha ? 3 : 1) : 0
  network_interface_id      = azurerm_network_interface.tailscale_router[count.index].id
  network_security_group_id = azurerm_network_security_group.tailscale_router[0].id
}

resource "azurerm_linux_virtual_machine" "tailscale_router" {
  count                 = var.enable_tailscale_router ? (var.enable_tailscale_ha ? 3 : 1) : 0
  name                  = "${local.prefix}-tailscale-az-${count.index == 0 ? "a" : (count.index == 1 ? "b" : "c")}"
  computer_name         = "andeslog-ts-az-${count.index == 0 ? "a" : (count.index == 1 ? "b" : "c")}"
  resource_group_name   = azurerm_resource_group.main.name
  location              = azurerm_resource_group.main.location
  # Chile Central has a four-vCPU subscription limit. Keep the established
  # router on its current size and fit the two zonal routers within that quota.
  size                  = count.index == 0 ? "Standard_B2als_v2" : "Standard_DS1_v2"
  admin_username        = "azureuser"
  network_interface_ids = [azurerm_network_interface.tailscale_router[count.index].id]
  zone                  = count.index == 0 ? null : tostring(count.index)
  custom_data           = filebase64("${path.module}/../../../scripts/tailscale-router-cloud-init.sh")
  admin_ssh_key {
    username   = "azureuser"
    public_key = var.tailscale_router_ssh_public_key
  }
  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }
  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }
  # A cloud-init script update must not replace an enrolled router and discard
  # its Tailscale identity. Apply changes in place or replace it deliberately.
  lifecycle {
    ignore_changes = [custom_data]
  }
  tags       = merge(local.common_tags, { Purpose = "tailscale-staging-router" })
  depends_on = [azurerm_network_interface_security_group_association.tailscale_router]
}

output "tailscale_staging_router_name" {
  value       = try(azurerm_linux_virtual_machine.tailscale_router[0].name, "")
  description = "VM experimental sin rutas activadas."
}

output "tailscale_router_names" {
  description = "Routers Azure preparados; sus rutas deben autorizarse antes de la activación."
  value       = azurerm_linux_virtual_machine.tailscale_router[*].name
}

resource "azurerm_network_security_rule" "files_from_tailscale_ha" {
  for_each                    = var.enable_tailscale_ha ? { b = 5, c = 6 } : {}
  name                        = "allow-smb-from-tailscale-router-${each.key}"
  priority                    = 101 + each.value
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "445"
  source_address_prefix       = "${cidrhost("10.20.30.0/27", each.value)}/32"
  destination_address_prefix  = "${var.tailscale_files_private_ip}/32"
  resource_group_name         = azurerm_resource_group.main.name
  network_security_group_name = azurerm_network_security_group.files_primary[0].name
  description                 = "SMB tras SNAT de uno de los routers HA."
}

resource "azurerm_network_security_rule" "files_from_tailscale_test" {
  count                       = var.enable_tailscale_files_test ? 1 : 0
  name                        = "allow-smb-from-tailscale-router-test"
  priority                    = 105
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "445"
  source_address_prefix       = "10.20.30.4/32"
  destination_address_prefix  = "${var.tailscale_files_private_ip}/32"
  resource_group_name         = azurerm_resource_group.main.name
  network_security_group_name = azurerm_network_security_group.files_primary[0].name
  description                 = "Prueba SMB tras SNAT por el router Tailscale."
}

resource "azurerm_virtual_machine_extension" "tailscale_files_test" {
  count                      = var.enable_tailscale_files_test ? (var.enable_tailscale_ha ? 3 : 1) : 0
  name                       = "andeslog-tailscale-files-test"
  virtual_machine_id         = azurerm_linux_virtual_machine.tailscale_router[count.index].id
  publisher                  = "Microsoft.Azure.Extensions"
  type                       = "CustomScript"
  type_handler_version       = "2.1"
  auto_upgrade_minor_version = true
  settings = jsonencode({
    commandToExecute = "bash -c 'echo ${filebase64("${path.module}/../../../scripts/${var.enable_tailscale_ha ? "tailscale-files-ha-azure.sh" : "tailscale-files-test-azure.sh"}")} | base64 -d | bash -s -- ${var.tailscale_files_private_ip}'"
  })
  depends_on = [azurerm_network_security_rule.files_from_tailscale_test, azurerm_network_security_rule.files_from_tailscale_ha]
}
