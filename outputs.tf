output "project_id" {
  description = "GCP project ID that owns every resource."
  value       = var.project_id
}

output "zone" {
  description = "Zone used by the Spot VM."
  value       = var.zone
}

output "instance_name" {
  description = "Compute Engine instance name of the dedicated server."
  value       = var.instance_name
}

output "bucket_name" {
  description = "GCS bucket that stores saves and the GameID file."
  value       = local.bucket_name
}

output "server_running" {
  description = "True when the Spot VM is part of the configuration."
  value       = length(google_compute_instance.server) > 0
}

output "external_ip" {
  description = "Ephemeral external IP of the VM, or null when the VM is disabled."
  value       = try(google_compute_instance.server[0].network_interface[0].access_config[0].nat_ip, null)
}

output "iap_ssh_command" {
  description = "gcloud command that opens an IAP-tunneled SSH session to the VM."
  value       = "gcloud compute ssh ${var.instance_name} --project=${var.project_id} --zone=${var.zone} --tunnel-through-iap"
}
