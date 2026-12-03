module "talos" {
  source = "../../modules/talos"

  providers = {
    proxmox = proxmox
  }

  image               = var.talos_image
  cluster             = var.talos_cluster_config
  nodes               = var.talos_nodes
  skip_cluster_health = var.skip_cluster_health
  inline_manifests = [
    {
      name     = "rook-external"
      contents = file("${path.module}/inline-manifests/rook-external.yaml")
    }
  ]
}
