variable "netbird_api_token" {
  type        = string
  sensitive   = true
  description = "NetBird API-Token"
}

variable "netbird_management_url" {
  type        = string
  default     = "https://api.netbird.io"
  description = "NetBird Management-URL"
}

variable "lan_targets" {
  type = map(object({
    address = string
    ports   = list(string)
  }))
  default = {
    envoy_lb        = { address = "192.168.0.152/32", ports = ["80", "443"] }
    kube_api        = { address = "192.168.0.100/32", ports = ["6443"] }
    talos_ctrl0     = { address = "192.168.0.101/32", ports = ["50000"] }
    proxmox_msa2    = { address = "192.168.0.50/32", ports = ["22", "443", "8006"] }
    proxmox_nipogi  = { address = "192.168.0.57/32", ports = ["22", "443", "8006"] }
    proxmox_aoostar = { address = "192.168.0.59/32", ports = ["22", "443", "8006"] }
  }
  description = "Ziele im LAN mit den erlaubten TCP-Ports"

  validation {
    condition     = alltrue([for t in var.lan_targets : can(cidrhost(t.address, 0)) && endswith(t.address, "/32")])
    error_message = "address must be a single host, for example 192.168.0.10/32."
  }

  validation {
    condition     = alltrue(flatten([for t in var.lan_targets : [for p in t.ports : can(tonumber(p)) && tonumber(p) >= 1 && tonumber(p) <= 65535]]))
    error_message = "ports must be numbers between 1 and 65535."
  }
}

