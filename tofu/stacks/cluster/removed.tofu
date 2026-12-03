removed {
  from = module.rook_external

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_namespace_v1.openbao

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_namespace_v1.external_secrets

  lifecycle {
    destroy = false
  }
}

removed {
  from = kubernetes_labels.node_roles

  lifecycle {
    destroy = false
  }
}
