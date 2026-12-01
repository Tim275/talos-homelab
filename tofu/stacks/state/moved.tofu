moved {
  from = azurerm_storage_account.state
  to   = module.state.azurerm_storage_account.this
}

moved {
  from = azurerm_storage_container.tfstate
  to   = module.state.azurerm_storage_container.this["tfstate"]
}

moved {
  from = azurerm_storage_management_policy.state
  to   = module.state.azurerm_storage_management_policy.this[0]
}

moved {
  from = azurerm_management_lock.state
  to   = module.state.azurerm_management_lock.this
}

moved {
  from = azurerm_storage_account.offsite
  to   = module.offsite.azurerm_storage_account.this
}

moved {
  from = azurerm_storage_container.openbao_backups
  to   = module.offsite.azurerm_storage_container.this["openbao-backups"]
}

moved {
  from = azurerm_management_lock.offsite
  to   = module.offsite.azurerm_management_lock.this
}
