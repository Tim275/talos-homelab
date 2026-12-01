variable "values" {
  description = "Ceph keys and mon data from mise run pve-rook-export, null keeps what is in the cluster"
  type = object({
    fsid                    = string
    mon_data                = string
    healthchecker_key       = string
    csi_rbd_node_key        = string
    csi_rbd_provisioner_key = string
    rgw_admin_access_key    = string
    rgw_admin_secret_key    = string
  })
  sensitive = true
}

variable "rgw_address" {
  description = "IPv4 address of the Ceph RGW (S3)"
  type        = string

  validation {
    condition     = can(cidrhost("${var.rgw_address}/32", 0))
    error_message = "rgw_address must be an IPv4 address."
  }
}
