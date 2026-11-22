locals {
  backup_function_name = "${local.prefix}-audit-${substr(sha256(var.subscription_id), 0, 8)}"
  function_host_name   = "${substr(replace(lower(var.project), "-", ""), 0, 11)}fn${substr(sha256(var.subscription_id), 0, 11)}"
}

# The Functions host needs its own storage. The backup account deliberately has
# shared keys disabled; the function accesses it only through managed identity.
resource "azurerm_storage_account" "function_host" {
  count               = var.enable_backup_audit ? 1 : 0
  name                = local.function_host_name
  resource_group_name = azurerm_resource_group.main.name
  location            = var.backup_function_location
  account_kind        = "StorageV2"
  account_tier        = "Standard"
  # Zone-redundant Flex Consumption requires its host storage to use ZRS.
  account_replication_type        = "ZRS"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  tags                            = merge(local.common_tags, { Purpose = "function-host" })
}

resource "azurerm_storage_container" "function_deploy" {
  count                 = var.enable_backup_audit ? 1 : 0
  name                  = "backup-audit-code"
  storage_account_id    = azurerm_storage_account.function_host[0].id
  container_access_type = "private"
}

resource "azurerm_user_assigned_identity" "backup_audit" {
  count               = var.enable_backup_audit ? 1 : 0
  name                = "${local.prefix}-audit-id"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  tags                = merge(local.common_tags, { Purpose = "backup-audit" })
}

resource "azurerm_role_assignment" "backup_audit_blob" {
  count                = var.enable_backup_audit ? 1 : 0
  scope                = azurerm_storage_account.backups.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.backup_audit[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_storage_container" "backup_audit" {
  count                 = var.enable_backup_audit ? 1 : 0
  name                  = "backup-audit"
  storage_account_id    = azurerm_storage_account.backups.id
  container_access_type = "private"
  depends_on            = [azurerm_role_assignment.blob_data_contributor]

  lifecycle {
    prevent_destroy = true
  }
}

import {
  for_each = var.adopt_retained_optional_data && var.enable_backup_audit ? { retained = true } : {}
  to       = azurerm_storage_container.backup_audit[0]
  id       = "/subscriptions/${var.subscription_id}/resourceGroups/${local.prefix}-rg/providers/Microsoft.Storage/storageAccounts/${local.storage_account_name}/blobServices/default/containers/backup-audit"
}

resource "azurerm_service_plan" "backup_audit" {
  count               = var.enable_backup_audit ? 1 : 0
  name                = "${local.prefix}-audit-plan"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.backup_function_location
  os_type             = "Linux"
  sku_name            = "FC1"
  # Flex Consumption spreads the app across availability zones in supported regions.
  zone_balancing_enabled = true
  tags                   = merge(local.common_tags, { Purpose = "backup-audit" })
}

resource "azurerm_function_app_flex_consumption" "backup_audit" {
  count                       = var.enable_backup_audit ? 1 : 0
  name                        = local.backup_function_name
  resource_group_name         = azurerm_resource_group.main.name
  location                    = var.backup_function_location
  service_plan_id             = azurerm_service_plan.backup_audit[0].id
  storage_container_type      = "blobContainer"
  storage_container_endpoint  = "${azurerm_storage_account.function_host[0].primary_blob_endpoint}${azurerm_storage_container.function_deploy[0].name}"
  storage_authentication_type = "StorageAccountConnectionString"
  storage_access_key          = azurerm_storage_account.function_host[0].primary_access_key
  runtime_name                = "python"
  runtime_version             = "3.12"
  instance_memory_in_mb       = 512
  maximum_instance_count      = 3
  https_only                  = true

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.backup_audit[0].id]
  }

  app_settings = {
    BACKUP_ACCOUNT_NAME = azurerm_storage_account.backups.name
    BACKUP_CONTAINER    = azurerm_storage_container.backups.name
    AUDIT_CONTAINER     = azurerm_storage_container.backup_audit[0].name
    MAX_BACKUP_BYTES    = tostring(var.backup_audit_max_bytes)
    AZURE_CLIENT_ID     = azurerm_user_assigned_identity.backup_audit[0].client_id
  }

  site_config {}

  tags       = merge(local.common_tags, { Purpose = "backup-audit" })
  depends_on = [azurerm_role_assignment.backup_audit_blob]
}

# The function code must be published before this resource can be created.
# scripts/lab.ps1 performs that two-stage apply without editing tracked files.
resource "azurerm_eventgrid_event_subscription" "backup_audit" {
  count                = var.enable_backup_audit && var.enable_backup_event_subscription ? 1 : 0
  name                 = "${local.prefix}-backup-created"
  scope                = azurerm_storage_account.backups.id
  included_event_types = ["Microsoft.Storage.BlobCreated"]

  subject_filter {
    subject_begins_with = "/blobServices/default/containers/${azurerm_storage_container.backups.name}/blobs/backups/"
    case_sensitive      = true
  }

  azure_function_endpoint {
    function_id                       = "${azurerm_function_app_flex_consumption.backup_audit[0].id}/functions/BackupAudit"
    max_events_per_batch              = 1
    preferred_batch_size_in_kilobytes = 64
  }
}
