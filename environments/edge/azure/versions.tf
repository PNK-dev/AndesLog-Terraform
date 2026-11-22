terraform {
  required_version = ">= 1.9.0"

  # This workspace is deliberately independent of the disposable lab roots.
  # The DNS name must survive a normal lab destroy and recreation.
  cloud {
    workspaces {
      name = "andeslog-edge-azure-fdd833d2"
    }
  }

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "= 5.8.0"
    }
  }
}
