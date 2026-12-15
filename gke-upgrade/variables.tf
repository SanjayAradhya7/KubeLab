variable "project_id" {
  description = "Floci project ID."
  type        = string
  default     = "floci-local"
}

variable "region" {
  description = "Region used for the emulated cluster."
  type        = string
  default     = "us-central1"
}

variable "cluster_name" {
  description = "Name of the emulated GKE cluster."
  type        = string
  default     = "floci-gke"
}

variable "node_count" {
  description = "Number of k3s nodes to start in the node pool."
  type        = number
  default     = 1

  validation {
    condition     = var.node_count >= 1 && floor(var.node_count) == var.node_count
    error_message = "node_count must be a positive whole number."
  }
}

variable "master_version" {
  description = "Optional target control-plane version for the upgrade demo."
  type        = string
  default     = null
}

variable "node_version" {
  description = "Optional target node-pool version for the upgrade demo."
  type        = string
  default     = null
}