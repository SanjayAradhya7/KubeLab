# Get GKE Credentials

export CLOUDSDK_AUTH_ACCESS_TOKEN=floci-fake-token
export CLOUDSDK_CORE_PROJECT=floci-local
export CLOUDSDK_API_ENDPOINT_OVERRIDES_CONTAINER=http://localhost:4588/container/

gcloud container clusters get-credentials gke-upgrade-demo \
  --region us-central1 \
  --project floci-local

# Any issues with worker node, remove it
sudo docker rm -f floci-worker-2

# Create new worker node (single command)
<
WORKER_NAME="floci-worker-3"
NODE_TOKEN=$(sudo docker exec 325f6a480ab9 cat /var/lib/rancher/k3s/server/node-token)

sudo docker run -d --name "$WORKER_NAME" \
  --hostname "$WORKER_NAME" \
  --privileged \
  --restart=unless-stopped \
  --tmpfs /run \
  --tmpfs /var/run \
  -e K3S_URL="https://172.17.0.3:6443" \
  -e K3S_TOKEN="$NODE_TOKEN" \
  rancher/k3s:v1.34.1-k3s1 agent
>
  
kubectl label node floci-worker-3 node-role.kubernetes.io/worker=true

# Check Node Registration & Container Status
# 1. Check if floci-worker-2 appeared in Kubernetes after a few seconds
kubectl get nodes -o wide

# 2. Check if the Docker container is Up or restarting
sudo docker ps -a --filter "name=floci-worker-2"

# 3. Inspect its startup logs if it still hasn't joined
sudo docker logs --tail 25 floci-worker-2


# Restrict workloads to deploy on master node
kubectl taint nodes 325f6a480ab9 node-role.kubernetes.io/control-plane:NoSchedule
 
# Recreate gke cluster
terraform plan -replace=google_container_cluster.lab
terraform apply -replace=google_container_cluster.lab

# Stop and start the container:
sudo docker stop floci-gcp-gke-floci-local-gke-upgrade-demo
sudo docker start floci-gcp-gke-floci-local-gke-upgrade-demo