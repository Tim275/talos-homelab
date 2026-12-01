moved {
  from = proxmox_virtual_environment_user.this["talos"]
  to   = module.api_token["talos"].proxmox_virtual_environment_user.this
}

moved {
  from = proxmox_user_token.this["talos"]
  to   = module.api_token["talos"].proxmox_user_token.this
}

moved {
  from = proxmox_acl.user["talos"]
  to   = module.api_token["talos"].proxmox_acl.user
}

moved {
  from = proxmox_acl.token["talos"]
  to   = module.api_token["talos"].proxmox_acl.token
}

moved {
  from = proxmox_virtual_environment_user.this["monitoring"]
  to   = module.api_token["monitoring"].proxmox_virtual_environment_user.this
}

moved {
  from = proxmox_user_token.this["monitoring"]
  to   = module.api_token["monitoring"].proxmox_user_token.this
}

moved {
  from = proxmox_acl.user["monitoring"]
  to   = module.api_token["monitoring"].proxmox_acl.user
}

moved {
  from = proxmox_acl.token["monitoring"]
  to   = module.api_token["monitoring"].proxmox_acl.token
}

moved {
  from = proxmox_virtual_environment_user.this["iac"]
  to   = module.api_token["iac"].proxmox_virtual_environment_user.this
}

moved {
  from = proxmox_user_token.this["iac"]
  to   = module.api_token["iac"].proxmox_user_token.this
}

moved {
  from = proxmox_acl.user["iac"]
  to   = module.api_token["iac"].proxmox_acl.user
}

moved {
  from = proxmox_acl.token["iac"]
  to   = module.api_token["iac"].proxmox_acl.token
}
