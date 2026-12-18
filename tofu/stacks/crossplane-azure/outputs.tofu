output "client_id" {
  value = azuread_application.crossplane.client_id
}

output "tenant_id" {
  value = data.azuread_client_config.current.tenant_id
}

output "subscription_id" {
  value = "72c89487-4bc9-4c91-a0f7-0cc51fc89336"
}
