# Scheduled Night Scale-to-Zero in Local GKE (Floci + K3s + KEDA)

This lab demonstrates **automated scheduled scale-to-zero** for both **application pods** and **worker nodes** between **10:00 PM and 6:00 AM IST** in a local GKE-emulated environment (Floci on K3s).

---

## 1. Architecture & Cluster Topology

Because native Kubernetes Horizontal Pod Autoscaler (HPA) cannot scale pods down to `0` replicas (minimum `1` replica) and Floci runs on Docker containers without a cloud VM hypervisor, this solution combines **KEDA** for pod-level scheduling with a **host-level Docker autoscaler script** for node-level scaling:

| Node Name | Role | Taint / Scheduling Rule | Lifecycle Behavior |
| :--- | :--- | :--- | :--- |
| **`7814894b334a`** | `control-plane` | Tainted (`NoSchedule`) | Runs **24/7**. Hosts K3s control plane, `metrics-server`, `metallb-system`, and **KEDA**. |
| **`floci-worker-1`** | `worker` (Baseline) | General worker | Runs **24/7**. Hosts baseline services (`nginx-lb`). |
| **`floci-worker-2`** | `worker` (Autoscaled) | Pinned target for `demo-app` | **Active 6:00 AM – 10:00 PM IST**; **Stopped (`NotReady`) 10:00 PM – 6:00 AM IST**. |

### How the End-to-End Scale-to-Zero Flow Works

1. **Night Shutdown (`10:00 PM IST`):**
   * **Step 1 (Pod Scale-to-Zero):** KEDA's `Cron` trigger ends its active window and scales `demo-app` from `2` replicas down to **`0`**. Pods exit cleanly within `5s` (`terminationGracePeriodSeconds: 5`).
   * **Step 2 (Node Scale-to-Zero):** Within 60 seconds, the host `cron` watcher (`floci-node-autoscaler.sh`) detects `0` active workload pods on `floci-worker-2` and executes `docker stop floci-worker-2`, reducing burst worker node capacity to **`0`**.
2. **Morning Wake-Up (`6:00 AM IST`):**
   * **Step 1 (Pod Creation):** KEDA's `Cron` trigger starts its active window and scales `demo-app` from `0` to **`2` replicas**. Because `floci-worker-2` is offline, these pods enter **`Pending`** state.
   * **Step 2 (Node Wake-Up):** Within 60 seconds, `floci-node-autoscaler.sh` detects `Pending` pods and executes `docker start floci-worker-2`. Once `floci-worker-2` becomes `Ready`, Kubernetes schedules and starts both pods (`1/1 Running`).

---

## 2. Project Files

```text
gke-scheduled-scaling/
├── keda-scheduled-scaling.yaml   # Demo Deployment + KEDA Cron ScaledObject
├── floci-node-autoscaler.sh      # Host Docker watcher simulating Cluster Autoscaler
└── README.md                     # Architecture & demo guide
```

---

## 3. Setup Summary

### A. KEDA Installation & Control-Plane Isolation
KEDA is installed on the cluster and pinned to the tainted control-plane node (`7814894b334a`) so stopping worker nodes never interrupts KEDA's scheduler:

```bash
kubectl apply --server-side -f <keda-v2.21.0-release-manifest-url>

for deploy in keda-operator keda-metrics-apiserver keda-admission; do
  kubectl patch deployment $deploy -n keda --type='json' -p='[
    {"op": "add", "path": "/spec/template/spec/nodeSelector", "value": {"node-role.kubernetes.io/control-plane": "true"}},
    {"op": "add", "path": "/spec/template/spec/tolerations", "value": [{"operator": "Exists"}]}
  ]'
done
```

### B. Workload & KEDA `ScaledObject` (`keda-scheduled-scaling.yaml`)
* **`Deployment` (`demo-app`):** Runs `nginx:alpine` pinned to `floci-worker-2` with `terminationGracePeriodSeconds: 5` so pods finish terminating before the node stops.
* **`ScaledObject` (`demo-app-night-shutdown`):** Uses KEDA's `cron` trigger in `Asia/Kolkata` timezone (`start: 0 6 * * *`, `end: 0 22 * * *`) with `minReplicaCount: 0` and `desiredReplicas: "2"`.

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: demo-app
  namespace: default
spec:
  replicas: 1
  selector:
    matchLabels:
      app: demo-app
  template:
    metadata:
      labels:
        app: demo-app
    spec:
      terminationGracePeriodSeconds: 5
      nodeSelector:
        kubernetes.io/hostname: floci-worker-2
      containers:
      - name: nginx
        image: nginx:alpine
        resources:
          requests:
            cpu: 50m
            memory: 64Mi
---
apiVersion: keda.sh/v1alpha1
kind: ScaledObject
metadata:
  name: demo-app-night-shutdown
  namespace: default
spec:
  scaleTargetRef:
    name: demo-app
  pollingInterval: 15
  cooldownPeriod: 30
  minReplicaCount: 0
  maxReplicaCount: 5
  triggers:
  - type: cron
    metadata:
      timezone: Asia/Kolkata
      start: 0 6 * * *
      end: 0 22 * * *
      desiredReplicas: "2"
```

Apply the manifest:

```bash
kubectl apply -f keda-scheduled-scaling.yaml
```

### C. Host Worker Node Autoscaler (`floci-node-autoscaler.sh`)
Runs every minute via `crontab` to bridge Kubernetes `Pending`/idle pod states with Docker container lifecycle:

* **Scale UP:** Checks `kubectl get pods -A --field-selector status.phase=Pending`. If `> 0` and `floci-worker-2` is stopped, runs `docker start floci-worker-2`.
* **Scale DOWN:** Checks non-system pods (`grep -Ev "^(kube-system|metallb-system)"`) on `floci-worker-2`. When `0` pods remain (verified twice 5 seconds apart to avoid terminating race conditions), runs `docker stop floci-worker-2`.

```bash
#!/bin/bash
WORKER="floci-worker-2"
export KUBECONFIG="${KUBECONFIG:-/home/matrix/.kube/config}"

# 1. Scale UP: If any pods are Pending, start floci-worker-2
PENDING_PODS=$(kubectl get pods -A --field-selector status.phase=Pending --no-headers 2>/dev/null | wc -l)

if [ "$PENDING_PODS" -gt 0 ]; then
  IS_RUNNING=$(docker inspect -f '{{.State.Running}}' "$WORKER" 2>/dev/null)
  if [ "$IS_RUNNING" = "false" ]; then
    echo "$(date): $PENDING_PODS pending pod(s) detected -> Starting $WORKER"
    docker start "$WORKER"
  fi
  exit 0
fi

# 2. Scale DOWN: Only stop floci-worker-2 when 0 workload pods (including Terminating) remain on it
IS_RUNNING=$(docker inspect -f '{{.State.Running}}' "$WORKER" 2>/dev/null)
if [ "$IS_RUNNING" = "true" ]; then
  ACTIVE_PODS=$(kubectl get pods -A --field-selector spec.nodeName="$WORKER" --no-headers 2>/dev/null | grep -Ev "^(kube-system|metallb-system)" | wc -l)
  if [ "$ACTIVE_PODS" -eq 0 ]; then
    sleep 5
    STILL_ACTIVE=$(kubectl get pods -A --field-selector spec.nodeName="$WORKER" --no-headers 2>/dev/null | grep -Ev "^(kube-system|metallb-system)" | wc -l)
    if [ "$STILL_ACTIVE" -eq 0 ]; then
      echo "$(date): 0 workload pods on $WORKER -> Stopping $WORKER"
      docker stop "$WORKER"
    fi
  fi
fi
```

Enable Docker group permissions and register the 1-minute `cron` job:

```bash
sudo usermod -aG docker $USER
chmod +x /home/matrix/floci-gcp/KubeLab/gke-scheduled-scaling/floci-node-autoscaler.sh
(crontab -l 2>/dev/null | grep -v "floci-node-autoscaler.sh"; echo "* * * * * /home/matrix/floci-gcp/KubeLab/gke-scheduled-scaling/floci-node-autoscaler.sh >> /tmp/floci-autoscaler.log 2>&1") | crontab -
```

---

## 4. How to Run a Live Demo (Without Waiting Until 10:00 PM)

### Simulate 10:00 PM Shutdown (`Pods -> 0`, then `floci-worker-2 -> NotReady`)
1. Set `end:` in `keda-scheduled-scaling.yaml` to **2 minutes ahead** of your current clock (`MM HH * * *`) and apply:
   ```bash
   sed -i 's/end: .*/end: <MM> <HH> * * */' keda-scheduled-scaling.yaml
   kubectl apply -f keda-scheduled-scaling.yaml
   ```
2. Watch KEDA terminate the pods and `cron` stop `floci-worker-2`:
   ```bash
   watch -n 5 "kubectl get pods -o wide; echo '---'; kubectl get nodes; echo '---'; tail -n 5 /tmp/floci-autoscaler.log"
   ```

### Simulate 6:00 AM Wake-Up (`Pending Pods -> 2`, then `floci-worker-2 -> Ready`)
1. Restore the production `10:00 PM` schedule (`0 22 * * *`) and apply:
   ```bash
   sed -i 's/end: .*/end: 0 22 * * */' keda-scheduled-scaling.yaml
   kubectl apply -f keda-scheduled-scaling.yaml
   ```
2. Observe `demo-app` create `2` `Pending` pods, `floci-node-autoscaler.sh` start `floci-worker-2` within 60 seconds, and both pods transition to `1/1 Running`.

---

## 5. Production GKE Equivalent
In a live Google Cloud GKE cluster, the same two-layer pattern applies natively without custom host scripts:
* **Pod Layer:** Use the exact same **KEDA `ScaledObject`** manifest (`minReplicaCount: 0`).
* **Node Layer:** Configure a dedicated GKE worker node pool with **Cluster Autoscaler (`--min-nodes=0 --max-nodes=3`)** (or **GKE Autopilot**), which automatically provisions VMs on `Pending` pods and deletes idle worker VMs after pods scale to `0`.
