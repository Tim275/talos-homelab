resource "proxmox_virtual_environment_firewall_alias" "lan" {
  name = "lan"
  cidr = "192.168.0.0/24"
}

resource "proxmox_virtual_environment_firewall_alias" "netbird" {
  name = "netbird"
  cidr = "100.64.0.0/10"
}

resource "proxmox_virtual_environment_firewall_ipset" "management" {
  name = "management"

  cidr {
    name = "192.168.0.169"
  }
}

resource "proxmox_virtual_environment_firewall_ipset" "kubernetes" {
  name = "kubernetes"

  cidr {
    name = "192.168.0.96/28"
  }
}

resource "proxmox_virtual_environment_firewall_alias" "local_network" {
  name = "local_network"
  cidr = "192.168.0.48/28"

  depends_on = [proxmox_virtual_environment_firewall_ipset.management]
}

resource "proxmox_virtual_environment_firewall_rules" "cluster" {
  rule {
    type   = "in"
    action = "ACCEPT"
    macro  = "Ceph"
    source = proxmox_virtual_environment_firewall_alias.lan.name
  }

  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "7301:7568"
    source  = proxmox_virtual_environment_firewall_alias.lan.name
    comment = "Ceph, Makro endet bei 7300"
  }

  rule {
    type   = "in"
    action = "ACCEPT"
    macro  = "Ping"
    source = proxmox_virtual_environment_firewall_alias.lan.name
  }

  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "9100,9633"
    source  = proxmox_virtual_environment_firewall_alias.lan.name
    comment = "node_exporter, smartctl_exporter"
  }

  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "80,443"
    source  = "+dc/${proxmox_virtual_environment_firewall_ipset.management.name}"
    comment = "nginx vor der WebGUI"
  }

  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "8006"
    source  = "+dc/${proxmox_virtual_environment_firewall_ipset.kubernetes.name}"
    comment = "API: pve-exporter, CI-Runner"
  }

  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "7443,9283,9926"
    source  = proxmox_virtual_environment_firewall_alias.lan.name
    comment = "RGW, Ceph-mgr Prometheus, ceph-exporter"
  }

  rule {
    type   = "in"
    action = "ACCEPT"
    proto  = "tcp"
    dport  = "22,80,443,8006"
    source = proxmox_virtual_environment_firewall_alias.netbird.name
  }
}

resource "proxmox_virtual_environment_cluster_firewall" "this" {
  enabled = true

  depends_on = [proxmox_virtual_environment_firewall_rules.cluster]
}
