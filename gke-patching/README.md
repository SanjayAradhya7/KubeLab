# Kubernetes Workload Patching Demo on Floci

This demo patches a Kubernetes Deployment running on the local k3s cluster
started by Floci. It uses `kubectl`; it does not require Terraform code
changes. Terraform was used to create the cluster in the
[`gke-upgrade`](../gke-upgrade/) project.

## What this demo shows

A patch is a targeted change to a running Kubernetes resource. Here the demo
changes a Deployment's container image and replica count:

- The image change (`nginx:1.26` to `nginx:1.27`) triggers a rolling update.
- The replica change increases the desired pod count from one to two.

For lasting changes in a production workflow, update and apply the source
manifest or use GitOps. Direct `kubectl` commands are useful for learning and
quick operational changes, but may be overwritten by a later deployment.

## Environment and limitations

Floci emulates the GKE API and starts a local k3s Kubernetes server through
Docker. The workload patch is sent to that actual local Kubernetes API, so
pods are created and rolled out on k3s.

This is different from the earlier GKE version demo: Terraform and the Floci
console can show a GKE version such as `1.37.3-gke.1094000`, while the local
k3s node reports `v1.34.1+k3s1`. Floci does not replace the k3s binaries when
the emulated GKE version changes.

## Requirements

- Floci running from the repository root with Docker socket access enabled.
- The existing `gke-upgrade-demo` cluster created by the
  [`gke-upgrade` Terraform example](../gke-upgrade/).
- `gcloud`, `gke-gcloud-auth-plugin`, and `kubectl`.

Start Floci from the repository root if it is not already running:

```sh
docker compose up -d
```

## Connect to the existing cluster

Configure gcloud to send GKE API calls to Floci, then fetch credentials for
the cluster:

```sh
export CLOUDSDK_API_ENDPOINT_OVERRIDES_CONTAINER="http://localhost:4588/container/"
export CLOUDSDK_API_ENDPOINT_OVERRIDES_SERVICEUSAGE="http://localhost:4588/"
export CLOUDSDK_CORE_SHOULD_PROMPT_TO_ENABLE_API=false

gcloud container clusters get-credentials gke-upgrade-demo \
  --region=us-central1 --project=floci-local
```

Check that kubectl is connected to the expected local cluster:

```sh
kubectl config current-context
kubectl get nodes
```

The `/container/` endpoint is for gcloud. Terraform uses a different,
host-mode endpoint; see the linked upgrade example.

## Create a demo workload

Create a namespace and a one-replica Deployment:

```sh
kubectl create namespace patch-demo
kubectl create deployment web \
  --image=nginx:1.26 --replicas=1 -n patch-demo
kubectl rollout status deployment/web -n patch-demo
```

Inspect the created Deployment and its container name:

```sh
kubectl get deployment web -n patch-demo \
  -o=jsonpath='{.spec.template.spec.containers[*].name}{"\n"}'
```

Use the name printed by that command in the image update. In this demo,
`kubectl set image deployment/web web=nginx:1.27 ...` returned
`unable to find container named "web"` because the container's name was
different from the Deployment's name. Do not assume those names match.

If the command prints `nginx`, update the image and scale the Deployment:

```sh
kubectl set image deployment/web nginx=nginx:1.27 -n patch-demo
kubectl scale deployment/web --replicas=2 -n patch-demo
```

If it prints a different container name, replace `nginx` on the left side of
the `=` with the name it printed. The image reference on the right remains
`nginx:1.27`.

## Verify the patch

Wait for the rollout and inspect the Deployment and pods:

```sh
kubectl rollout status deployment/web -n patch-demo
kubectl get deployment web -n patch-demo -o wide
kubectl get pods -n patch-demo -o wide
```

Expect the Deployment's image to be `nginx:1.27` and its available replicas
to reach `2`. If the rollout does not complete, inspect its details and events:

```sh
kubectl describe deployment web -n patch-demo
kubectl get events -n patch-demo --sort-by=.lastTimestamp
```

The pre-demo cluster check showed the k3s node as `Ready`, with the existing
nginx and kube-system pods running. Re-run the checks above to verify the
current state after the patch.

## Declarative alternative

For a repeatable, reviewable change, store the Deployment's desired state in a
YAML manifest and apply it:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
  namespace: patch-demo
spec:
  replicas: 2
  selector:
    matchLabels:
      app: web
  template:
    metadata:
      labels:
        app: web
    spec:
      containers:
        - name: nginx
          image: nginx:1.27
```

Save it as `web.yaml` and run:

```sh
kubectl apply -f web.yaml
```

The manifest's container name must match the existing Deployment's container
name if it is being applied as an update.

## Clean up

Delete the demo namespace and its Deployment:

```sh
kubectl delete namespace patch-demo
```

This removes only the patch demo workload, not the Floci cluster.
