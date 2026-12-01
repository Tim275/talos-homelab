variable "api_token" {
  description = "API token, alternatively PROXMOX_VE_API_TOKEN"
  type        = string
  default     = null
  sensitive   = true
}

variable "admin_password" {
  type        = string
  default     = null
  sensitive   = true
  description = "nur beim ersten apply"
}

variable "cloudflare_token" {
  description = "Cloudflare token for the ACME DNS challenge"
  type        = string
  sensitive   = true
  ephemeral   = true
}

variable "insecure" {
  type        = bool
  default     = false
  description = "true nur beim ersten apply, bevor das ACME-Zertifikat da ist"
}
