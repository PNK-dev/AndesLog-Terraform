terraform {
  required_version = ">= 1.7.0"

  cloud {
    workspaces {
      name = "andeslog-lab-azure-fdd833d2"
    }
  }

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "= 5.8.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
