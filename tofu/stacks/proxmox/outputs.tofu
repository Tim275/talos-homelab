output "talos_token" {
  description = "proxmox_api_token für tofu/"
  value       = module.api_token["talos"].value
  sensitive   = true
}

output "monitoring_token_value" {
  description = "monitoring.pve-exporter-token.token_value"
  value       = regex("[^=]+$", module.api_token["monitoring"].value)
  sensitive   = true
}

output "iac_token" {
  description = "PROXMOX_VE_API_TOKEN für diesen Stack"
  value       = module.api_token["iac"].value
  sensitive   = true
}
