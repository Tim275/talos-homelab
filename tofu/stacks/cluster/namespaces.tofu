# Labels setzt Argo CD (base/namespace.yaml)
resource "kubernetes_namespace_v1" "openbao" {
  depends_on = [module.talos]

  metadata {
    name = "openbao"
  }

  lifecycle {
    ignore_changes = [metadata]
  }
}

resource "kubernetes_namespace_v1" "external_secrets" {
  depends_on = [module.talos]

  metadata {
    name = "external-secrets"
  }

  lifecycle {
    ignore_changes = [metadata]
  }
}

moved {
  from = module.openbao.kubernetes_namespace_v1.openbao
  to   = kubernetes_namespace_v1.openbao
}

moved {
  from = module.openbao.kubernetes_namespace_v1.external_secrets
  to   = kubernetes_namespace_v1.external_secrets
}

removed {
  from = module.openbao.kubernetes_secret_v1.seal_key

  lifecycle {
    destroy = false
  }
}
