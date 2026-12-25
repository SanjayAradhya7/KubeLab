# Pods Communicating Through Services Demo (`pods-service-demo`)

A hands-on Kubernetes demo showing how ephemeral Pods communicate reliably using a **`ClusterIP` Service**, **CoreDNS** service discovery, **`kube-proxy`** load balancing, and automatic **Deployment self-healing**.

---

## Architecture & Packet Flow

```text
+-------------------------------------------------------------------+
| Kubernetes Cluster (K3s)                                          |
|                                                                   |
|  +------------------------+                                       |
|  | svc-client-pod         |                                       |
|  | (BusyBox HTTP Client)  |                                       |
|  +-----------+------------+                                       |
|              | 1. DNS Lookup: http://backend-svc                  |
|              v                                                    |
|  +------------------------+                                       |
|  | CoreDNS                | -> Resolves backend-svc to ClusterIP  |
|  +-----------+------------+    (e.g., 10.43.x.x)                  |
|              |                                                    |
|              v                                                    |
|  +------------------------+                                       |
|  | Service: backend-svc   | -> kube-proxy kernel rules (DNAT)     |
|  | ClusterIP :80          |    load-balance 50/50 to port :8080   |
|  +-----+------------+-----+                                       |
|        |            |                                             |
|        v            v                                             |
|  +-----------+ +-----------+                                      |
|  | Replica 1 | | Replica 2 |  (backend-deploy: 2x BusyBox httpd)  |
|  | Port 8080 | | Port 8080 |  Each serves its own hostname & IP   |
|  +-----------+ +-----------+                                      |
+-------------------------------------------------------------------+
```

### How It Works
1. **Service Discovery (CoreDNS):** `svc-client-pod` calls `http://backend-svc` without knowing any backend Pod IP addresses.
2. **Port Mapping (`port` vs `targetPort`):** Clients connect to standard port **`80`** on `backend-svc`, which maps to port **`8080`** on the backend containers.
3. **Load Balancing (`kube-proxy`):** `kube-proxy` programs Linux kernel rules on every node to distribute traffic across all healthy replicas matching `app: svc-demo-backend`.
4. **Zero-Downtime Self-Healing (`Deployment` + `Endpoints`):** When a backend Pod is deleted or crashes, the Service immediately removes the dead IP from its `Endpoints` list while the Deployment spins up a replacement Pod.

---

## Step 1: Create the Manifest (`pods-service-demo.yaml`)

Save the following YAML manifest to `pods-service-demo.yaml`:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: backend-deploy
  namespace: default
spec:
  replicas: 2
  selector:
    matchLabels:
      app: svc-demo-backend
  template:
    metadata:
      labels:
        app: svc-demo-backend
    spec:
      containers:
        - name: web
          image: busybox:1.36
          ports:
            - containerPort: 8080
          resources:
            requests:
              cpu: 25m
              memory: 32Mi
          command: ["/bin/sh", "-c"]
          args:
            - |
              mkdir -p /www
              echo "Response from Pod: $(hostname) (IP: $(hostname -i))" > /www/index.html
              httpd -f -p 8080 -h /www
---
apiVersion: v1
kind: Service
metadata:
  name: backend-svc
  namespace: default
spec:
  type: ClusterIP
  selector:
    app: svc-demo-backend
  ports:
    - protocol: TCP
      port: 80
      targetPort: 8080
---
apiVersion: v1
kind: Pod
metadata:
  name: svc-client-pod
  namespace: default
  labels:
    app: svc-demo-client
spec:
  containers:
    - name: client
      image: busybox:1.36
      resources:
        requests:
          cpu: 25m
          memory: 32Mi
      command: ["/bin/sh", "-c"]
      args:
        - |
          while true; do
            echo "[$(date)] Calling backend-svc:80 -> $(wget -qO- http://backend-svc)"
            sleep 5
          done
```

---

## Step 2: Deploy the Resources

Apply the manifest to your cluster:

```bash
kubectl apply -f pods-service-demo.yaml
```

---

## Step 3: Verify Service Discovery & Load Balancing

1. **Inspect the Service, Endpoints, and Pods:**
   ```bash
   kubectl get svc,endpoints,pods -l 'app in (svc-demo-backend,svc-demo-client)' -o wide
   ```
   Confirm that:
   - `service/backend-svc` has a `CLUSTER-IP` on port `80/TCP`.
   - `endpoints/backend-svc` lists **two `IP:8080` endpoints** matching your two `backend-deploy-*` Pods.
   - All three Pods show `1/1 Running`.

2. **Stream the client Pod logs to observe round-robin load balancing:**
   ```bash
   kubectl logs -f svc-client-pod
   ```
   Every 5 seconds, the output alternates between both backend Pod hostnames and Pod IPs:
   ```text
   [Fri Dec 25 10:15:05 UTC 2026] Calling backend-svc:80 -> Response from Pod: backend-deploy-857b7b56df-5bd7v (IP: 10.42.3.5)
   [Fri Dec 25 10:15:10 UTC 2026] Calling backend-svc:80 -> Response from Pod: backend-deploy-857b7b56df-s7f24 (IP: 10.42.1.6)
   ```
   *(Press `Ctrl+C` to stop streaming logs.)*

---

## Step 4: Test Zero-Downtime Self-Healing (Failover)

1. **Delete one of the two backend Pods:**
   ```bash
   FIRST_POD=$(kubectl get pods -l app=svc-demo-backend -o jsonpath='{.items[0].metadata.name}')
   kubectl delete pod "$FIRST_POD"
   ```

2. **Watch `Endpoints` update automatically with the replacement Pod's new IP:**
   ```bash
   kubectl get endpoints backend-svc
   kubectl get pods -l app=svc-demo-backend -o wide
   ```

3. **Verify uninterrupted client traffic:**
   ```bash
   kubectl logs --tail=10 svc-client-pod
   ```
   `svc-client-pod` continues receiving responses without errors, seamlessly switching to the surviving replica and then including the newly created replacement Pod.

---

## Troubleshooting Notes

- **Updating standalone Pod fields (`spec.containers[*].args`):** Kubernetes forbids modifying `args` or `command` on an existing standalone `Pod`. If you edit `svc-client-pod` in `pods-service-demo.yaml`, delete and recreate it:
  ```bash
  kubectl delete pod svc-client-pod
  kubectl apply -f pods-service-demo.yaml
  ```
- **Resource type syntax in `kubectl delete`:** Run `kubectl delete pod <pod-name>` (not `kubectl delete pod pod/<pod-name>`).

---

## Step 5: Clean Up

Remove all resources created by this demo:

```bash
kubectl delete -f pods-service-demo.yaml
```
