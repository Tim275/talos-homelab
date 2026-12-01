module "offsite" {
  source = "../../modules/protected-storage-account"

  name                      = var.offsite_storage_account_name
  resource_group_name       = azurerm_resource_group.state.name
  location                  = azurerm_resource_group.state.location
  access_tier               = "Cool"
  containers                = ["openbao-backups"]
  shared_access_key_enabled = true
  lock_name                 = "offsite"
}
