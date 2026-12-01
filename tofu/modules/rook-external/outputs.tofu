output "namespace" {
  description = "Namespace holding the Rook external-mode secrets"
  value       = kubernetes_namespace_v1.this.metadata[0].name
}
