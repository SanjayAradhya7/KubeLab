output "cluster_name" {
  description = "Name of the emulated GKE cluster."
  value       = google_container_cluster.lab.name
}

output "cluster_location" {
  description = "Location of the emulated GKE cluster."
  value       = google_container_cluster.lab.location
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint for the local k3s cluster."
  value       = google_container_cluster.lab.endpoint
}
