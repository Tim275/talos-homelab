output "status_page_url" {
  value       = "${var.uptime_kuma_url}/status/${uptimekuma_status_page.homelab.slug}"
  description = "Status-Seiten-URL"
}

output "monitor_count" {
  description = "Number of monitors"
  value       = length(uptimekuma_monitor_http.app) + 2
}
