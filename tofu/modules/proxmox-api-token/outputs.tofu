output "id" {
  description = "Token ID (user!token)"
  value       = proxmox_user_token.this.id
}

output "value" {
  description = "Full API token, PVEAPIToken format"
  value       = proxmox_user_token.this.value
  sensitive   = true
}
