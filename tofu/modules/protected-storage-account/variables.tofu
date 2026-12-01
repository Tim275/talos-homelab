variable "access_tier" {
  description = "Hot or Cool"
  type        = string
  default     = "Hot"

  validation {
    condition     = contains(["Hot", "Cool"], var.access_tier)
    error_message = "access_tier must be Hot or Cool."
  }
}

variable "containers" {
  description = "Private blob containers to create"
  type        = set(string)
}

variable "delete_versions_after_days" {
  description = "Delete old blob versions after this many days, null keeps them"
  type        = number
  default     = null
}

variable "location" {
  description = "Azure region"
  type        = string
}

variable "lock_name" {
  description = "Name of the CanNotDelete lock"
  type        = string
}

variable "name" {
  description = "Storage account name, globally unique"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.name))
    error_message = "name must be 3-24 lowercase letters or digits."
  }
}

variable "resource_group_name" {
  description = "Resource group of the account"
  type        = string
}

variable "shared_access_key_enabled" {
  description = "Allow account keys and SAS, false means Entra ID only"
  type        = bool
}
