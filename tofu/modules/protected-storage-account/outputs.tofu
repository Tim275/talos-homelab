output "containers" {
  description = "Container IDs by name"
  value       = { for k, c in azurerm_storage_container.this : k => c.id }
}

output "id" {
  description = "Storage account ID"
  value       = azurerm_storage_account.this.id
}

output "name" {
  description = "Storage account name"
  value       = azurerm_storage_account.this.name
}
