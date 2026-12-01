resource "azurerm_resource_group" "state" {
  name     = var.resource_group_name
  location = var.location
}

module "state" {
  source = "../../modules/protected-storage-account"

  name                       = var.storage_account_name
  resource_group_name        = azurerm_resource_group.state.name
  location                   = azurerm_resource_group.state.location
  containers                 = ["tfstate"]
  shared_access_key_enabled  = false
  delete_versions_after_days = 30
  lock_name                  = "state"
}
