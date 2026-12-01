output "client_configuration" {
  description = "talosctl client configuration"
  value       = data.talos_client_configuration.this
  sensitive   = true
}

output "kube_config" {
  description = "Cluster kubeconfig and client certificates"
  value       = talos_cluster_kubeconfig.this
  sensitive   = true
}

output "machine_config" {
  description = "Rendered machine configuration per node"
  value       = data.talos_machine_configuration.this
  sensitive   = true
}
