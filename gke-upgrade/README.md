# GKE Version Upgrade Demo with Terraform and Floci

This project demonstrates Terraform's GKE control-plane and node-pool version
update workflow against [Floci](https://floci.io/floci-gcp/), a local Google
Cloud API emulator.

> **Important:** Floci models GKE API version updates, but does not upgrade the
> Kubernetes binaries in its local k3s container. This demo exercises Terraform
> plans, API requests, and emulator state; it is not a real GKE version
> upgrade.

## Why upgrade a GKE cluster?

Cluster upgrades are needed to:

- Receive Kubernetes and node-image security fixes.
- Stay on GKE-supported versions and avoid end-of-support versions.
- Pick up bug fixes, reliability improvements, and newer Kubernetes features.
- Keep the control plane and node pools within GKE's supported version-skew
  policy.

The **control plane** runs the Kubernetes API and management components. A
**node pool** runs the machines and Kubernetes components that execute
workloads. In a real GKE upgrade, operators commonly upgrade the control plane
first, verify cluster health, then upgrade node pools. Node upgrades can evict
and restart workloads, so capacity, PodDisruptionBudgets, and maintenance
settings should be checked first.

## What this demo changes

The Terraform configuration manages a cluster and separately managed node
pool in project `floci-local`, region `us-central1`, named
`gke-upgrade-demo`.

The upgrade target used in this demo is:

```text
1.37.3-gke.1094000
```

In [`terraform.tfvars`](./terraform.tfvars), both `master_version` and
`node_version` are set to that target. The workflow was applied in stages:

1. Set `master_version` to the target and apply the control-plane update.
2. Set `node_version` to the target and apply the node-pool update.

This version is used as an emulator/API demonstration value. Do not assume it
is available for a real GKE cluster; choose a target listed as supported by
that cluster.

## Floci versus real GKE

| What you inspect | Result in this demo |
| --- | --- |
| Floci/GKE API version recorded by Terraform | `1.37.3-gke.1094000` |
| Kubernetes version reported by the local k3s node | `v1.34.1+k3s1` |

This difference is expected. Floci returns the GKE API version value to
Terraform and its console, while `kubectl` connects to the actual local k3s
server. Updating the GKE API version in Floci does not replace that server or
change its k3s version.

On real GKE, Google manages the control plane, and GKE upgrades node-pool
machines according to the selected upgrade strategy. Workloads may be
rescheduled during node-pool upgrades. This local emulator does not reproduce
those binary upgrades, machine replacements, or workload disruptions.

## Requirements

- Docker and Docker Compose
- Terraform 1.5 or later
- Docker socket access enabled for Floci in the repository's
  `docker-compose.yml`

## Start Floci

From the repository root:

```sh
docker compose up -d
```

The Floci GCP API is published on port `4588`. Docker socket access allows
Floci to start the local k3s container.

## Terraform provider configuration

The Google provider is configured in [`main.tf`](./main.tf) to send GKE API
requests to Floci:

```hcl
provider "google" {
  project      = var.project_id
  region       = var.region
  access_token = "floci"

  container_custom_endpoint = "http://container.localhost:4588/"
}
```

The token is a placeholder because Floci does not validate credentials. The
`container.localhost` host-mode endpoint is required for Terraform's GKE API
routing; do not replace it with a `/container/` path endpoint. This provider
configuration must not be used to manage real Google Cloud resources.

## Create the baseline cluster

For an initial create, leave `master_version` and `node_version` as `null` in
[`terraform.tfvars`](./terraform.tfvars). Initialize and apply from this
directory:

```sh
terraform init
terraform plan
terraform apply
```

The node pool has a configured machine type, disk size, and label, along with
autoscaling and management settings. Floci can store and return these
settings, but does not provision Compute Engine VMs or run autoscaling, repair,
or auto-upgrade control loops. `ignore_node_count_changes` avoids drift because
Floci does not emulate Compute Engine instance-group sizes.

## Run the version-update demo

After creating the baseline, use the same target value for both stages.

### 1. Update the control plane

Set `master_version` in `terraform.tfvars` to the target version and leave
`node_version` as `null`:

```hcl
master_version = "1.37.3-gke.1094000"
node_version   = null
```

Review the plan and apply:

```sh
terraform plan
terraform apply
```

### 2. Update the node pool

After the control-plane update, set the node-pool version to the same target:

```hcl
master_version = "1.37.3-gke.1094000"
node_version   = "1.37.3-gke.1094000"
```

Review and apply the node-pool change:

```sh
terraform plan
terraform apply
```

## Verify the result

Check Terraform's recorded API values and ensure there are no remaining
configuration changes:

```sh
terraform state show google_container_cluster.lab
terraform state show google_container_node_pool.primary
terraform plan
```

Check the local Kubernetes data plane:

```sh
kubectl get nodes
kubectl get pods -A
```

For this demo, the node should be `Ready` and the pods should be running.
`kubectl get nodes` is expected to continue reporting the local k3s version
(`v1.34.1+k3s1` in the observed run), even when Terraform and the Floci
console show `1.37.3-gke.1094000`.

## Connect with gcloud and kubectl

With `gcloud`, `gke-gcloud-auth-plugin`, and `kubectl` installed, configure
gcloud's GKE API endpoints to use Floci and fetch credentials:

```sh
export CLOUDSDK_API_ENDPOINT_OVERRIDES_CONTAINER="http://localhost:4588/container/"
export CLOUDSDK_API_ENDPOINT_OVERRIDES_SERVICEUSAGE="http://localhost:4588/"
export CLOUDSDK_CORE_SHOULD_PROMPT_TO_ENABLE_API=false

gcloud container clusters get-credentials gke-upgrade-demo \
  --region=us-central1 --project=floci-local
kubectl get nodes
```

The `/container/` path is for gcloud. Terraform uses the separate host-mode
endpoint shown above.

## Clean up

Remove the emulated cluster and its local k3s container with:

```sh
terraform destroy
```

For Floci's GKE API behavior and limitations, see the
[Floci GKE documentation](https://floci.io/floci-gcp/services/gke/).
