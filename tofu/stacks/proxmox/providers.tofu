terraform {
  required_version = ">= 1.12.0"
  backend "azurerm" {
    resource_group_name  = "rg-tofu-state"
    storage_account_name = "tofustatehomelab"
    container_name       = "tfstate"
    key                  = "proxmox.tfstate"
    use_azuread_auth     = true
    use_oidc             = true
    subscription_id      = "72c89487-4bc9-4c91-a0f7-0cc51fc89336"
  }

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.122.0"
    }
  }
}

# api_token oder PROXMOX_VE_API_TOKEN (iac_token), nur beim allerersten apply root@pam per Passwort
provider "proxmox" {
  endpoint  = "https://msa2proxmox.timourhomelab.org:8006/"
  api_token = var.api_token
  insecure  = var.insecure
}
