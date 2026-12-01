mock_provider "azurerm" {
  mock_resource "azurerm_storage_account" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Storage/storageAccounts/teststate01"
    }
  }
}

variables {
  name                      = "teststate01"
  resource_group_name       = "rg-test"
  location                  = "germanywestcentral"
  containers                = ["tfstate"]
  lock_name                 = "state"
  shared_access_key_enabled = false
}

run "hardened_defaults" {
  command = plan

  assert {
    condition     = azurerm_storage_account.this.blob_properties[0].versioning_enabled && !azurerm_storage_account.this.allow_nested_items_to_be_public
    error_message = "versioning on, public access off"
  }

  assert {
    condition     = azurerm_management_lock.this.lock_level == "CanNotDelete"
    error_message = "account must be locked"
  }

  assert {
    condition     = length(azurerm_storage_management_policy.this) == 0
    error_message = "no version cleanup unless asked for"
  }
}

run "version_cleanup" {
  command = plan

  variables {
    delete_versions_after_days = 30
  }

  assert {
    condition     = length(azurerm_storage_management_policy.this) == 1
    error_message = "cleanup policy expected"
  }
}

run "rejects_invalid_name" {
  command = plan

  variables {
    name = "Tofu-State"
  }

  expect_failures = [var.name]
}
