variable "image" {
  description = "Talos image configuration"
  type = object({
    factory_url           = optional(string, "https://factory.talos.dev")
    schematic_path        = string
    version               = string
    update_schematic_path = optional(string)
    update_version        = optional(string)
    arch                  = optional(string, "amd64")
    platform              = optional(string, "nocloud")
    proxmox_datastore     = optional(string, "local")
  })
}

variable "cluster" {
  description = "Talos cluster configuration"
  type = object({
    name                          = string
    vip                           = optional(string)
    gateway                       = string
    subnet_mask                   = optional(string, "24")
    talos_machine_config_version  = optional(string)
    proxmox_cluster               = string
    kubernetes_version            = string
    gateway_api_version           = string
    kube_prometheus_stack_version = string
    extra_manifests               = optional(list(string), [])
    cilium = object({
      bootstrap_manifest_path = string
      values_base_path        = string
      values_overlay_path     = string
    })
  })
}

variable "nodes" {
  description = "Configuration for cluster nodes"
  type = map(object({
    host_node           = string
    machine_type        = string
    datastore_id        = optional(string, "local-zfs")
    ip                  = string
    mac_address         = string
    vm_id               = number
    cpu                 = number
    ram_dedicated       = number
    ram_floating        = optional(number)
    update              = optional(bool, false)
    igpu                = optional(bool, false)
    os_disk_size        = optional(number, 50)
    ceph_disk_size      = optional(number, 0)
    ceph_disk_datastore = optional(string)
    # node-pool: leer = kein Label (Control-Planes) — node-restriction.kubernetes.io/-Prefix
    # blockt kubelet-gesetzte Labels
    pool        = optional(string, "")
    node_taints = optional(map(string), {}) # taint-key => effect
  }))

  validation {
    condition     = alltrue([for n in var.nodes : contains(["controlplane", "worker"], n.machine_type)])
    error_message = "machine_type must be controlplane or worker."
  }

  validation {
    condition     = anytrue([for n in var.nodes : n.machine_type == "controlplane"])
    error_message = "At least one node must be a controlplane."
  }
}

variable "skip_cluster_health" {
  description = "Skip the Talos health check (CI)"
  type        = bool
  default     = false
}

variable "inline_manifests" {
  description = "Further manifests Talos applies at bootstrap"
  type = list(object({
    name     = string
    contents = string
  }))
  default = []
}
