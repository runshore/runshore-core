output "project_id" {
  value = var.project_id
}

output "region" {
  value = var.region
}

output "cluster_name" {
  value = google_container_cluster.platform.name
}

output "cluster_endpoint" {
  value     = google_container_cluster.platform.endpoint
  sensitive = true
}

output "network_name" {
  value = google_compute_network.platform.name
}

output "subnet_name" {
  value = google_compute_subnetwork.gke.name
}

output "get_credentials_command" {
  value = "gcloud container clusters get-credentials ${google_container_cluster.platform.name} --region ${var.region} --project ${var.project_id}"
}
