mock_provider "proxmox" {}

variables {
  user_id    = "tofu@pve"
  token_name = "talos"
  role_id    = "Tofu"
}

run "same_role_for_user_and_token" {
  command = plan

  assert {
    condition     = proxmox_acl.user.role_id == "Tofu" && proxmox_acl.token.role_id == "Tofu"
    error_message = "user and token need the same role"
  }

  assert {
    condition     = proxmox_acl.user.path == "/" && proxmox_acl.token.propagate
    error_message = "ACL on / with propagate"
  }
}

run "rejects_user_without_realm" {
  command = plan

  variables {
    user_id = "tofu"
  }

  expect_failures = [var.user_id]
}
