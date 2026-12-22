# Demo: Pods Communicating on the Same Node in Kubernetes

This project demonstrates how **two separate Pods scheduled onto the exact same worker node** communicate over the node's local CNI network (`veth` pairs + local bridge) using a **ClusterIP Service** (`web-svc`) and **direct Pod IP routing**, while remaining isolated at the `localhost` and filesystem levels.

---

## 1. Architecture Overview

Unlike containers inside the same Pod (which share `localhost` and `emptyDir` volumes), two separate Pods on the same worker node have **isolated network and mount namespaces**:

* **Backend Pod (`web-pod`):** Runs `nginx:alpine` on port `80` with its own unique Pod IP (e.g., `10.42.5.2`).
* **Service (`web-svc`):** A `ClusterIP` Service (e.g., `10.43.123.28`) providing stable CoreDNS resolution (`http://web-svc`) that routes traffic to `web-pod`.
* **Client Pod (`client-pod`):** Runs `busybox:1.36` with its own unique Pod IP (e.g., `10.42.5.3`), querying `http://web-svc` every 10 seconds.
* **Scheduling (`nodeSelector`):** Both Pods specify `kubernetes.io/hostname: <worker-node-name>` to guarantee they land on the exact same worker node.

### Same-Pod Containers vs. Same-Node Pods

| Feature | Containers in Same Pod | Pods on Same Node |
| :--- | :--- | :--- |
| **Network Identity** | Share 1 Pod IP and `localhost` (`127.0.0.1`) | Separate network namespaces and unique Pod IPs |
| **Traffic Path** | Kernel loopback interface (`lo`) | Node virtual Ethernet pairs (`veth`) + local CNI bridge |
| **Port Conflicts** | Cannot bind the same port | Both Pods can bind port `80` independently |
| **Storage Sharing** | Share `emptyDir` volumes directly | Cannot share `emptyDir`; requires `hostPath` or a shared `PersistentVolume` (`RWX`) |

---

## 2. Prerequisites

* A running Kubernetes / K3s cluster (`kubectl` configured and working).
* At least one `Ready` worker node.

Check your cluster nodes and copy the hostname of the target worker node:

```bash
kubectl get nodes --show-labels
```

*(Look for `kubernetes.io/hostname=<your-worker-node-name>`, such as `floci-worker-1` or `floci-worker-3`.)*

---

## 3. Step 1: Create the Manifest (`pods-same-node-demo.yaml`)

Create `pods-same-node-demo.yaml` and replace `<your-worker-node-name>` with your target worker node's hostname:

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: web-pod
  namespace: default
  labels:
    app: same-node-web
spec:
  nodeSelector:
    kubernetes.io/hostname: <your-worker-node-name>
  containers:
    - name: nginx
      image: nginx:alpine
      ports:
        - containerPort: 80
      resources:
        requests:
          cpu: 50m
          memory: 54Mi
---
apiVersion: v1
kind: Service
metadata:
  name: web-svc
  namespace: default
spec:
  selector:
    app: same-node-web
  ports:
    - protocol: TCP
      port: 80
      targetPort: 80
---
apiVersion: v1
kind: Pod
metadata:
  name: client-pod
  namespace: default
  labels:
    app: same-node-client
spec:
  nodeSelector:
    kubernetes.io/hostname: <your-worker-node-name>
  containers:
    - name: busybox
      image: busybox:1.36
      resources:
        requests:
          cpu: 25m
          memory: 32Mi
      command: ["/bin/sh", "-c"]
      args:
        - |
          while true; do
            echo "[$(date)] Calling web-svc -> $(wget -qO- http://web-svc | grep -o '<title>.*</title>')"
            sleep 10
          done
```

### How Each Resource Works

1. **`nodeSelector` (`kubernetes.io/hostname`):** Constrains the Kubernetes scheduler so both `web-pod` and `client-pod` are placed on the exact same worker node.
2. **`web-svc` (`ClusterIP`):** Matches `app: same-node-web` and registers `web-svc.default.svc.cluster.local` in CoreDNS.
3. **`client-pod` loop:**
   * `while true; do ... done` keeps the BusyBox container running continuously.
   * `wget -qO- http://web-svc` resolves `web-svc` via CoreDNS, sends an HTTP GET request over the node's local CNI network, suppresses progress bars (`-q`), and streams the HTML to stdout (`-O-`).
   * `grep -o '<title>.*</title>'` extracts only the page title (`<title>Welcome to nginx!</title>`).
   * `sleep 10` pauses 10 seconds between requests.

---

## 4. Step 2: Deploy the Demo

Apply the manifest to your cluster:

```bash
kubectl apply -f pods-same-node-demo.yaml
```

---

## 5. Step 3: Verify Same-Node Placement & Pod IPs

Confirm both Pods are `1/1 Running` on the **same node** with **two separate IP addresses**:

```bash
kubectl get pods -l 'app in (same-node-web,same-node-client)' -o wide
```

**Expected output:**

```text
NAME         READY   STATUS    RESTARTS   AGE   IP          NODE             NOMINATED NODE   READINESS GATES
client-pod   1/1     Running   0          31s   10.42.5.3   floci-worker-3   <none>           <none>
web-pod      1/1     Running   0          31s   10.42.5.2   floci-worker-3   <none>           <none>
```

* **`NODE` column:** Both Pods are scheduled on the identical node (`floci-worker-3`).
* **`IP` column:** Each Pod has its own distinct IP (`10.42.5.2` vs. `10.42.5.3`).

---

## 6. Step 4: Verify Pod-to-Pod Communication

### A. Check Client Logs (Service DNS -> ClusterIP -> Pod)

```bash
kubectl logs client-pod
```

**Expected output:**

```text
wget: can't connect to remote host (10.43.123.28): Connection refused
[Tue Dec 22 17:37:04 UTC 2026] Calling web-svc -> 
[Tue Dec 22 17:37:15 UTC 2026] Calling web-svc -> <title>Welcome to nginx!</title>
[Tue Dec 22 17:37:25 UTC 2026] Calling web-svc -> <title>Welcome to nginx!</title>
```

> **Note on the first line:** If `client-pod` executes its first `wget` a second or two before Nginx inside `web-pod` finishes booting, the initial call returns `Connection refused`. Subsequent calls succeed once `web-pod` is ready.

### B. Check Backend Nginx Logs (Verify Client Pod IP)

```bash
kubectl logs web-pod
```

**Expected output:**

```text
10.42.5.3 - - [22/Dec/2026:17:37:15 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
10.42.5.3 - - [22/Dec/2026:17:37:25 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
```

Notice that Nginx logs incoming HTTP `200` requests arriving directly from `client-pod`'s IP (`10.42.5.3`).

### C. Test Direct Pod-IP Communication (Bypassing the Service)

Fetch `web-pod`'s IP dynamically and connect directly from `client-pod`:

```bash
WEB_IP=$(kubectl get pod web-pod -o jsonpath='{.status.podIP}')
kubectl exec client-pod -- wget -qO- http://$WEB_IP | grep -o '<title>.*</title>'
```

**Expected output:**

```text
<title>Welcome to nginx!</title>
```

### D. Confirm `localhost` Is Isolated Between Pods

Prove that two separate Pods on the same node do **not** share `127.0.0.1`:

```bash
kubectl exec client-pod -- wget -T 2 -qO- http://localhost:80
```

**Expected output:**

```text
wget: can't connect to remote host (127.0.0.1): Connection refused
```

---

## 7. Step 5: Troubleshooting Common Issues

* **Pods stuck in `Pending`:**
  * Run `kubectl describe pod web-pod` and check the `Events` section.
  * Ensure the node specified in `nodeSelector` (`kubernetes.io/hostname`) is in `Ready` status (`kubectl get nodes`) and has at least `75m` CPU and `86Mi` memory free.
  * Note that `nodeSelector` cannot be modified on a running Pod—delete and re-apply the manifest after editing it.
* **`strict decoding error: unknown field "spec.command"` or `"spec.args"`:**
  * Ensure `command:` and `args:` are indented under `spec.containers[]` (aligned with `image:` and `resources:`), not directly under `spec:`.
* **`502 Bad Gateway` on `kubectl logs`:**
  * Occurs if a Pod was scheduled onto a worker node that subsequently went `NotReady`. Force-delete the stale Pod (`kubectl delete pod <name> --force --grace-period=0`) and re-apply on a `Ready` node.

---

## 8. Step 6: Clean Up

Remove the Pods and Service created by this demo:

```bash
kubectl delete -f pods-same-node-demo.yaml
```
