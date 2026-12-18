variable "location" {
  description = "Azure region"
  type        = string
  default     = "germanywestcentral"
}

variable "assignable_roles" {
  description = "Roles Crossplane may assign inside its resource group"
  type        = list(string)
  default     = ["Storage Blob Data Reader", "Key Vault Secrets User"]
}

variable "monthly_budget_eur" {
  description = "Budget alert for the resource group"
  type        = number
  default     = 5
}
