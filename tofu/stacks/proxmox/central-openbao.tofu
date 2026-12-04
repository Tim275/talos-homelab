locals {
  central_openbao = {
    msa2proxmox = { id = 1062, ip = "192.168.0.62", disk = proxmox_storage_zfspool.local_zfs.id }
    nipogi      = { id = 1063, ip = "192.168.0.63", disk = proxmox_storage_lvmthin.local_lvm.id }
    aoostar     = { id = 1064, ip = "192.168.0.64", disk = proxmox_storage_zfspool.local_zfs.id }
  }
}

resource "proxmox_download_file" "debian_13" {
  for_each = local.central_openbao

  node_name           = each.key
  datastore_id        = "local"
  content_type        = "vztmpl"
  url                 = "http://download.proxmox.com/images/system/debian-13-standard_13.6-1_amd64.tar.zst"
  checksum            = "4c0c27ca6ceab5ef0b84db57825a00f26157ef1854bafe97297813e1cbe8ecb8cc9c453cab6b3b0efe1ba193a50c47ece1e41d950e411b8730b835b71e9e754b"
  checksum_algorithm  = "sha512"
  overwrite_unmanaged = true
}

resource "proxmox_virtual_environment_container" "central_openbao" {
  for_each = local.central_openbao

  node_name     = each.key
  vm_id         = each.value.id
  unprivileged  = true
  start_on_boot = true

  initialization {
    hostname = "bao-${each.key}"

    ip_config {
      ipv4 {
        address = "${each.value.ip}/24"
        gateway = "192.168.0.1"
      }
    }

    dns {
      servers = ["192.168.0.1"]
    }

    user_account {
      keys = var.ssh_public_keys
    }
  }

  cpu {
    cores = 1
  }

  memory {
    dedicated = 1024
    swap      = 0
  }

  disk {
    datastore_id = each.value.disk
    size         = 8
  }

  features {
    nesting = true
  }

  network_interface {
    name     = "eth0"
    bridge   = "vmbr0"
    firewall = true
  }

  operating_system {
    template_file_id = proxmox_download_file.debian_13[each.key].id
    type             = "debian"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "proxmox_virtual_environment_firewall_options" "central_openbao" {
  for_each = local.central_openbao

  node_name    = each.key
  container_id = proxmox_virtual_environment_container.central_openbao[each.key].vm_id
  enabled      = true
  input_policy = "DROP"
}

resource "proxmox_virtual_environment_firewall_rules" "central_openbao" {
  for_each = local.central_openbao

  node_name    = each.key
  container_id = proxmox_virtual_environment_container.central_openbao[each.key].vm_id

  rule {
    type   = "in"
    action = "ACCEPT"
    proto  = "tcp"
    dport  = "8200"
    source = proxmox_virtual_environment_firewall_alias.lan.name
  }

  rule {
    type   = "in"
    action = "ACCEPT"
    proto  = "tcp"
    dport  = "8200"
    source = proxmox_virtual_environment_firewall_alias.netbird.name
  }

  rule {
    type   = "in"
    action = "ACCEPT"
    proto  = "tcp"
    dport  = "22"
    source = "+dc/${proxmox_virtual_environment_firewall_ipset.management.name}"
  }

  rule {
    type   = "in"
    action = "ACCEPT"
    macro  = "Ping"
    source = proxmox_virtual_environment_firewall_alias.lan.name
  }

  dynamic "rule" {
    for_each = { for k, v in local.central_openbao : k => v if k != each.key }

    content {
      type    = "in"
      action  = "ACCEPT"
      proto   = "tcp"
      dport   = "8201"
      source  = rule.value.ip
      comment = "raft ${rule.key}"
    }
  }

  dynamic "rule" {
    for_each = { for k, v in local.central_openbao : k => v if k != each.key }

    content {
      type    = "in"
      action  = "ACCEPT"
      proto   = "vrrp"
      source  = rule.value.ip
      comment = "keepalived ${rule.key}"
    }
  }

  depends_on = [proxmox_virtual_environment_firewall_options.central_openbao]
}
