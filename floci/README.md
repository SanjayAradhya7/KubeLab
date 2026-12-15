# Floci local GCP emulator

This folder runs [Floci](https://floci.io/floci-gcp/), a local emulator for
Google Cloud APIs, together with the Floci web UI. It is useful for developing
and testing against supported GCP APIs without creating Google Cloud resources.

## Services

| Service | Address | Purpose |
| --- | --- | --- |
| `floci-gcp` | `http://localhost:4588` | GCP emulator API |
| `floci-ui` | `http://localhost:4500` | Web console connected to the emulator |

The UI is configured to use the `floci-local` project. The emulator's data is
stored in the `data/` directory next to `docker-compose.yml`, mounted into
`/app/data` in the container. The `hybrid` storage mode keeps state across
container restarts.

## Start Floci

Run these commands from this directory:

```sh
docker compose up -d
docker compose ps
```

Open [http://localhost:4500](http://localhost:4500) to use the web console.
GCP SDKs and tools can connect to the emulator at
`http://localhost:4588`; configure each tool's endpoint or emulator variable
as required by that service.

To follow the emulator logs:

```sh
docker compose logs -f floci-gcp
```

Stop the containers with:

```sh
docker compose down
```

This preserves the local `data/` directory.

## Docker-backed services

The Compose configuration mounts `/var/run/docker.sock` into `floci-gcp`.
Floci uses this to start Docker-backed service data planes, including GKE's
local k3s clusters and other supported services. Without Docker socket access,
those data planes cannot start.

**Security note:** access to the Docker socket can grant a container broad
control over the host. Use this Compose setup only in a trusted local
development environment.

## Using Terraform

Terraform's Google provider can target Floci for supported APIs. For GKE, use
the provider's host-mode custom endpoint:

```hcl
provider "google" {
  project      = "floci-local"
  region       = "us-central1"
  access_token = "floci"

  container_custom_endpoint = "http://container.localhost:4588/"
}
```

Floci does not validate the placeholder access token. The `container.localhost`
endpoint is specific to Terraform's GKE API routing; do not replace it with a
`/container/` path endpoint. See the [GKE Terraform example](../gke-terraform/)
for a complete cluster configuration and usage instructions.
