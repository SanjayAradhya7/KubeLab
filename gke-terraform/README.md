# GKE with Terraform on Floci

This example uses [Floci](https://floci.io/floci-gcp/), a local emulator for
Google Cloud APIs, to create and manage a GKE-compatible cluster with
Terraform. Floci handles GKE control-plane API requests and, by default,
starts local k3s containers through Docker. It does **not** create a
Google-hosted GKE cluster or any Google Cloud resources.

## What you need

- Docker and Docker Compose
- Terraform 1.5 or later
- Docker socket access for Floci, enabled in the repository's
  `docker-compose.yml`

## Start Floci

From the repository root, start the services:

```sh
docker compose up -d
```

Floci's GCP API is published on port `4588`. The included Compose
configuration mounts the Docker socket so Floci can start the local k3s
container when Terraform creates a cluster.

## Configure the Terraform provider

The Google provider can target Floci by setting its GKE custom endpoint:

```hcl
provider "google" {
  project      = "floci-local"
  region       = "us-central1"
  access_token = "floci"

  container_custom_endpoint = "http://container.localhost:4588/"
}
```

The `access_token` is a placeholder: Floci does not validate credentials.
The custom endpoint is the important part. The `container.localhost` hostname
routes GKE API requests to Floci on the host's loopback interface. Keep this
in **host mode**; do not use a `/container/` path in the Terraform endpoint,
because the Google provider strips the final path segment when resolving it.

This provider configuration is for local development only. Do not use it to
manage Google Cloud resources.

## Create a cluster with Terraform

The configuration in this directory uses the Google provider to create a
cluster and a separately managed node pool. Initialize and apply it from this
directory:

```sh
terraform init
terraform plan
terraform apply
```

Defaults are project `floci-local`, region `us-central1`, cluster name
`floci-gke`, and one k3s node. Customize them with Terraform variables:

```sh
terraform apply -var="cluster_name=demo" -var="node_count=2"
```

The node pool ignores live node-count refresh because Floci does not emulate
Compute Engine instance-group sizes. Terraform still uses the configured
initial count when it creates the pool.

The node pool also demonstrates node configuration (`machine_type`,
`disk_size_gb`, and labels), autoscaling bounds, and management settings.
Floci accepts and returns these settings for Terraform state, but it does not
provision Google Compute Engine VMs or run autoscaling, repair, or upgrade
control loops.

## Connect to the cluster

The cluster endpoint output is provided by Floci's local k3s API server. To
use `gcloud` to write kubeconfig and `kubectl` to connect, install `gcloud`,
`gke-gcloud-auth-plugin`, and `kubectl`, then set the emulator endpoints:

```sh
export CLOUDSDK_API_ENDPOINT_OVERRIDES_CONTAINER="http://localhost:4588/container/"
export CLOUDSDK_API_ENDPOINT_OVERRIDES_SERVICEUSAGE="http://localhost:4588/"
export CLOUDSDK_CORE_SHOULD_PROMPT_TO_ENABLE_API=false

gcloud container clusters get-credentials floci-gke \
  --region=us-central1 --project=floci-local
kubectl get nodes
```

If you change the cluster name, region, or project ID, use those same values
in the `gcloud` command. The `/container/` path above is for `gcloud`; it is
different from the host-mode endpoint configured for Terraform.

## Delete the cluster

From this directory, remove the cluster and its local k3s container with:

```sh
terraform destroy
```

For emulator configuration, supported operations, and limitations, see the
[Floci GKE documentation](https://floci.io/floci-gcp/services/gke/).
