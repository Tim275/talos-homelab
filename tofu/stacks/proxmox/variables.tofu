variable "api_token" {
  type      = string
  default   = null
  sensitive = true
}

variable "admin_password" {
  type        = string
  default     = null
  sensitive   = true
  description = "nur beim ersten apply"
}

variable "cloudflare_token" {
  type      = string
  sensitive = true
  ephemeral = true
}

variable "insecure" {
  type        = bool
  default     = false
  description = "true nur beim ersten apply, bevor das ACME-Zertifikat da ist"
}
