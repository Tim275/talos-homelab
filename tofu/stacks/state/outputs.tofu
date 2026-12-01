output "container_name" {
  description = "Container holding the state files"
  value       = one(keys(module.state.containers))
}

output "resource_group" {
  description = "Resource group of the state backend"
  value       = azurerm_resource_group.state.name
}

output "storage_account_name" {
  description = "Storage account of the state backend"
  value       = module.state.name
}
