project_id   = "floci-local"
region       = "us-central1"
cluster_name = "gke-upgrade-demo"
node_count   = 1

# Leave these null for the initial apply. Set each to a supported target
# version to demonstrate a control-plane or node-pool version update.
master_version = "1.37.3-gke.1094000"
node_version   = "1.37.3-gke.1094000"