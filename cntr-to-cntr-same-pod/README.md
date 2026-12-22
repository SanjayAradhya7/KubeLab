# Intra-Pod Container Communication Demo (`pod-comm-demo`)

This lab demonstrates how two containers inside the same Kubernetes Pod communicate over **`localhost` (shared network namespace)** and share files via an **`emptyDir` volume (shared bind mount)**.

---

## Architecture Overview

| Component | Role | Details |
| :--- | :--- | :--- |
| **`pod-comm-demo`** | Multi-container Pod | Schedules both containers onto the same worker node with a shared IP and loopback (`127.0.0.1`). |
| **`shared-logs`** | `emptyDir` Volume | Temporary host directory created on the node for the lifetime of the Pod. |
| **`nginx-server`** | Web Server Container | Runs `nginx:alpine` on port `80` and mounts `shared-logs` at `/usr/share/nginx/html`. |
| **`sidecar-client`** | Sidecar Helper Container | Runs `busybox:1.36`, mounts `shared-logs` at `/shared`, writes `index.html`, and polls `http://localhost:80` every 10s. |

---

## Step 1: Create the Pod Manifest (`containers-comm.yaml`)

Create a file named `containers-comm.yaml` with the following configuration:

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: pod-comm-demo
  namespace: default
  labels:
    app: pod-comm-demo
spec:
  volumes:
    - name: shared-logs
      emptyDir: {}
  containers:
    # Container 1: Serves HTTP on port 80 and reads from the shared volume
    - name: nginx-server
      image: nginx:alpine
      ports:
        - containerPort: 80
      resources:
        requests:
          cpu: 50m
          memory: 54Mi
      volumeMounts:
        - name: shared-logs
          mountPath: /usr/share/nginx/html

    # Container 2: Writes to the shared volume and queries Nginx via localhost
    - name: sidecar-client
      image: busybox:1.36
      resources:
        requests:
          cpu: 25m
          memory: 32Mi
      command: ["/bin/sh", "-c"]
      args:
        - |
          echo "<h1> Hello from sidecar-client via emptyDir! </h1>" > /shared/index.html
          while true; do
            echo "[$(date)] Fetching from localhost:80 -> $(wget -qO- http://localhost:80)"
            sleep 10
          done
      volumeMounts:
        - name: shared-logs
          mountPath: /shared
```

---

## Step 2: Deploy the Pod

Apply the manifest to your Kubernetes cluster:

```bash
kubectl apply -f containers-comm.yaml
```

---

## Step 3: Verify Both Containers Are Running

1. **Check the `READY` column (`2/2`) and assigned worker node:**
   ```bash
   kubectl get pod pod-comm-demo -o wide
   ```

2. **List the container names inside the Pod:**
   ```bash
   kubectl get pod pod-comm-demo -o jsonpath='{.spec.containers[*].name}{"
"}'
   ```

3. **Inspect detailed container states and volume mounts:**
   ```bash
   kubectl describe pod pod-comm-demo
   ```

---

## Step 4: Verify `localhost` + `emptyDir` Communication

1. **Check `sidecar-client` logs** to confirm it wrote `index.html` and fetched it from `nginx-server` over `localhost:80`:
   ```bash
   kubectl logs pod-comm-demo -c sidecar-client
   ```
   Expected output (printed every 10 seconds):
   ```text
   [Tue Dec 22 ...] Fetching from localhost:80 -> <h1> Hello from sidecar-client via emptyDir! </h1>
   ```

2. **Check `nginx-server` access logs** to confirm incoming HTTP requests from `127.0.0.1`:
   ```bash
   kubectl logs pod-comm-demo -c nginx-server
   ```

---

## Step 5: Test Live File Sharing & Kernel Inode Identity

1. **Update `/shared/index.html` from inside `sidecar-client`:**
   ```bash
   kubectl exec pod-comm-demo -c sidecar-client -- sh -c 'echo "<h2>Live update from sidecar!</h2>" > /shared/index.html'
   ```

2. **Read the updated file immediately from `nginx-server`:**
   ```bash
   kubectl exec pod-comm-demo -c nginx-server -- cat /usr/share/nginx/html/index.html
   ```

3. **Verify both containers point to the exact same Linux kernel inode:**
   ```bash
   kubectl exec pod-comm-demo -c sidecar-client -- ls -li /shared/index.html
   kubectl exec pod-comm-demo -c nginx-server -- ls -li /usr/share/nginx/html/index.html
   ```
   *(The first number on both lines—the inode ID—will be identical.)*

---

## Step 6: Clean Up

Delete the demo Pod and remove its temporary `emptyDir` volume when finished:

```bash
kubectl delete -f containers-comm.yaml
```
