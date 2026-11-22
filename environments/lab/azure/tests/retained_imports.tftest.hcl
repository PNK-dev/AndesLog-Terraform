mock_provider "azurerm" {}
mock_provider "random" {}
variables {
  subscription_id              = "00000000-0000-0000-0000-000000000001"
  create_files_storage_account = false
  enable_remote_access         = true
  enable_files_dr_replica      = true
  enable_erp_integration       = true
  adopt_retained_data          = true
}
run "imports_are_addressable" {
  command = plan
  override_resource {
    target = azurerm_resource_group.main
    values = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/andeslog-lab-rg" }
  }
  override_resource {
    target = azurerm_storage_account.shared_files_existing[0]
    values = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/andeslog-lab-rg/providers/Microsoft.Storage/storageAccounts/filesprimary" }
  }
  override_resource {
    target = azurerm_storage_account.files_dr[0]
    values = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/andeslog-lab-rg/providers/Microsoft.Storage/storageAccounts/filessecondary" }
  }
  override_resource { target = azurerm_storage_share.files_dr[0] }
  override_resource {
    target = azurerm_storage_account.backups
    values = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/andeslog-lab-rg/providers/Microsoft.Storage/storageAccounts/backupdata" }
  }
  override_resource { target = azurerm_storage_container.backups }
  override_resource {
    target = azurerm_storage_account.erp_events[0]
    values = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/andeslog-lab-rg/providers/Microsoft.Storage/storageAccounts/eventsdata" }
  }
  override_resource { target = azurerm_storage_container.erp_events[0] }
}
