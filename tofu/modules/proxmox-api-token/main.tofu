resource "proxmox_virtual_environment_user" "this" {
  user_id = var.user_id
}

resource "proxmox_user_token" "this" {
  user_id    = proxmox_virtual_environment_user.this.user_id
  token_name = var.token_name
}

# privsep: only what both ACLs allow is effective
resource "proxmox_acl" "user" {
  user_id   = proxmox_virtual_environment_user.this.user_id
  role_id   = var.role_id
  path      = "/"
  propagate = true
}

resource "proxmox_acl" "token" {
  token_id  = proxmox_user_token.this.id
  role_id   = var.role_id
  path      = "/"
  propagate = true
}
