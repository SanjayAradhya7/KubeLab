# Troubleshooting Commands

## Establish a connection from local to Floci

```sh
docker compose up -d
```

## Check running containers and the current kubectl context

```sh
sudo docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
kubectl config get-contexts
```

## Switch back to the static-IP floci-control-plane cluster (6443)

```sh
kubectl config use-context default
```

## Get GKE credentials

```sh
export CLOUDSDK_AUTH_ACCESS_TOKEN=floci-fake-token
export CLOUDSDK_CORE_PROJECT=floci-local
export CLOUDSDK_API_ENDPOINT_OVERRIDES_CONTAINER=http://localhost:4588/container/

gcloud container clusters get-credentials gke-upgrade-demo \
  --region us-central1 \
  --project floci-local
```

## Remove a worker node with issues

```sh
sudo docker rm -f floci-worker-2
```

## Create a new worker node

```sh
WORKER_NAME="floci-worker-3"
NODE_TOKEN=$(sudo docker exec floci-control-plane cat /var/lib/rancher/k3s/server/node-token)

sudo docker run -d --name "$WORKER_NAME" \
  --hostname "$WORKER_NAME" \
  --privileged \
  --restart=unless-stopped \
  --network k3s-net \
  --ip 172.28.0.13 \
  --tmpfs /run \
  --tmpfs /var/run \
  -e K3S_URL="https://172.28.0.10:6443" \
  -e K3S_TOKEN="$NODE_TOKEN" \
  rancher/k3s:v1.34.1-k3s1 agent
```

## Label worker nodes

```sh
kubectl label node floci-worker-1 node-role.kubernetes.io/worker=true
kubectl label node floci-worker-2 node-role.kubernetes.io/worker=true
kubectl label node floci-worker-3 node-role.kubernetes.io/worker=true
```

## Check node registration and container status

Check whether `floci-worker-2` has appeared in Kubernetes after a few seconds:

```sh
kubectl get nodes -o wide
```

Check whether the worker container is running or restarting:

```sh
sudo docker ps -a --filter "name=floci-worker-1"
```

Inspect its startup logs if it still has not joined:

```sh
sudo docker logs --tail 25 floci-worker-1
```

## Restrict workloads to the master node

```sh
kubectl taint nodes 325f6a480ab9 node-role.kubernetes.io/control-plane:NoSchedule
```

## Recreate the GKE cluster

```sh
terraform plan -replace=google_container_cluster.lab
terraform apply -replace=google_container_cluster.lab
```

## Stop and start the container

```sh
sudo docker stop floci-gcp-gke-floci-local-gke-upgrade-demo
sudo docker start floci-gcp-gke-floci-local-gke-upgrade-demo
```
