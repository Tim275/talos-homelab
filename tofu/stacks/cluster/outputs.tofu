output "kube_config" {
  description = "Admin kubeconfig"
  value       = module.talos.kube_config.kubeconfig_raw
  sensitive   = true
}

output "talos_config" {
  description = "talosctl client config"
  value       = module.talos.client_configuration.talos_config
  sensitive   = true
}
