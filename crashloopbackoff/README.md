# CrashLoopBackOff Demo on Floci

This lab intentionally starts a container that exits with an error, shows how
to diagnose its `CrashLoopBackOff` status, and fixes the Deployment. It uses
the existing `gke-upgrade-demo` local k3s cluster started by Floci; it does
not create another cluster, require Terraform changes, create Google Cloud
resources, or change the GKE control plane.

## What CrashLoopBackOff means

`CrashLoopBackOff` is a Pod status indicating that a container keeps exiting
and Kubernetes is waiting before attempting another restart. The increasing
delay is a backoff; it is not itself the root cause. In this lab, the cause is
deliberate: the container prints a message and exits with status `1`.

Common real causes include a failing application command, invalid
configuration, missing files or permissions, failed health checks, and
out-of-memory termination. Check the container's previous logs and Pod
events to identify the actual cause.

## Requirements

- Floci running with Docker socket access enabled.
- The `gke-upgrade-demo` cluster created by the
  [`gke-upgrade` Terraform example](../gke-upgrade/).
- `gcloud`, `gke-gcloud-auth-plugin`, and `kubectl`.

Start Floci from the repository root if it is not already running:

```sh
docker compose up -d
```

## Connect to the local cluster

Configure gcloud to use Floci's GKE and Service Usage endpoints, then fetch
credentials for the existing cluster:

```sh
export CLOUDSDK_API_ENDPOINT_OVERRIDES_CONTAINER="http://localhost:4588/container/"
export CLOUDSDK_API_ENDPOINT_OVERRIDES_SERVICEUSAGE="http://localhost:4588/"
export CLOUDSDK_CORE_SHOULD_PROMPT_TO_ENABLE_API=false

gcloud container clusters get-credentials gke-upgrade-demo \
  --region=us-central1 --project=floci-local
```

Confirm that kubectl is pointed at the local cluster:

```sh
kubectl config current-context
kubectl get nodes
```

## Reproduce the failure

From this directory, create the namespace and apply the deliberately broken
Deployment. The namespace command is safe to repeat:

```sh
kubectl create namespace crash-demo --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f deployment-broken.yaml
kubectl get pods -n crash-demo -w
```

Wait until the Pod shows `CrashLoopBackOff`, then press `Ctrl+C` to stop
watching. Find its name:

```sh
kubectl get pods -n crash-demo
```

Use the Pod name from that output to inspect its details, previous container
logs, and recent events:

```sh
kubectl describe pod <pod-name> -n crash-demo
kubectl logs <pod-name> -n crash-demo --previous
kubectl get events -n crash-demo --sort-by=.lastTimestamp
```

The previous logs should show the intentional failure message. The container
exits with code `1`; Kubernetes restarts it and backs off between attempts.

## What happened in this demo

The demo used the existing Floci cluster and a separate `crash-demo`
namespace:

1. Applied [`deployment-broken.yaml`](./deployment-broken.yaml), whose BusyBox
   shell prints a message and exits with status `1`.
2. Watched the Pod restart until Kubernetes reported `CrashLoopBackOff`.
3. Use Pod status, previous-container logs, and namespace events to identify
   the intentional non-zero exit as the cause.
4. Applied [`deployment-fixed.yaml`](./deployment-fixed.yaml), which changes
   the container command to a process that stays alive.
5. Checked the rollout and Pod status.

The Deployment's `restartPolicy` is not set explicitly; Deployments use
`Always` for their Pods. That is why Kubernetes restarts the exited container.
Deleting only the Pod would not fix the problem: the Deployment would recreate
it with the same failing command.

## Correct the Deployment

Apply the corrected manifest. It keeps the same Deployment but changes the
container command so the process remains alive:

```sh
kubectl apply -f deployment-fixed.yaml
kubectl rollout status deployment/crash-demo -n crash-demo
kubectl get pods -n crash-demo
```

The Pod should reach `Running` with `1/1` containers ready. The fix is to
correct the failing process; merely deleting a crash-looping Pod would not
solve the cause because its Deployment would create another Pod with the same
broken command.

## Troubleshooting checklist

Start by finding the Pod and its restart count:

```sh
kubectl get pods -n crash-demo -o wide
```

Inspect the Pod's last termination reason, exit code, and Kubernetes events:

```sh
kubectl describe pod <pod-name> -n crash-demo
kubectl get events -n crash-demo --sort-by=.lastTimestamp
```

Read the current or previous container logs. `--previous` is especially
useful after a container has restarted:

```sh
kubectl logs <pod-name> -n crash-demo
kubectl logs <pod-name> -n crash-demo --previous
```

Use the evidence to check common production causes:

| What to investigate | What to check |
| --- | --- |
| Application exits during startup | Previous logs, exit code, command, and arguments |
| Missing or invalid configuration | Pod description, ConfigMap/Secret references, and application logs |
| Liveness or startup probe keeps failing | Probe settings and events from `kubectl describe pod` |
| Container ran out of memory | Last termination reason (often `OOMKilled`), limits, and memory usage |
| Dependency, file, or permission problem | Application logs and mounted paths/configuration |

A readiness-probe failure alone does not restart a container; it marks the Pod
unready so it stops receiving Service traffic. `ImagePullBackOff` is also
different: Kubernetes cannot pull the image, so the container has not started.

## Clean up

Delete the demo namespace and all resources created in it:

```sh
kubectl delete namespace crash-demo
```

This removes only the lab workload, not the Floci cluster.
