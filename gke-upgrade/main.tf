provider "google" {
  project      = var.project_id
  region       = var.region
  access_token = "floci"

  container_custom_endpoint = "http://container.localhost:4588/"
}

resource "google_container_cluster" "lab" {
  name     = var.cluster_name
  location = var.region

  initial_node_count       = 1
  remove_default_node_pool = true
  deletion_protection      = false
  min_master_version       = var.master_version
}

resource "google_container_node_pool" "primary" {
  name               = "${var.cluster_name}-pool"
  location           = var.region
  cluster            = google_container_cluster.lab.name
  initial_node_count = var.node_count
  version            = var.node_version

  node_config {
    machine_type = "e2-standard-2"
    disk_size_gb = 50

    labels = {
      workload = "experiment"
    }
  }

  autoscaling {
    min_node_count = 1
    max_node_count = 3
  }

  management {
    auto_repair  = true
    auto_upgrade = false
  }

  # Floci does not emulate Compute Engine instance group sizes.
  ignore_node_count_changes = true
}
