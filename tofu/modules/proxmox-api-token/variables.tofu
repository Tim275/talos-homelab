variable "role_id" {
  description = "Role granted to user and token on /"
  type        = string
}

variable "token_name" {
  description = "Name of the API token"
  type        = string
}

variable "user_id" {
  description = "Service user, for example tofu@pve"
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@(pve|pam)$", var.user_id))
    error_message = "user_id must look like name@pve or name@pam."
  }
}
