variable "location" {
  description = "Azure region"
  type        = string
  default     = "germanywestcentral"
}

variable "offsite_storage_account_name" {
  description = "Storage account for off-site backups"
  type        = string
  default     = "homelaboffsitebackup"
}

variable "resource_group_name" {
  description = "Resource group for state and backups"
  type        = string
  default     = "rg-tofu-state"
}

variable "storage_account_name" {
  description = "Storage account of the state backend"
  type        = string
  default     = "tofustatehomelab"
}
