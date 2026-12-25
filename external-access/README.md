# External Users Accessing Applications (`NodePort` & `Traefik Ingress`)

This demo project demonstrates how **external users** outside a Kubernetes cluster reach internal Pods using two foundational Kubernetes networking patterns:
1. **`NodePort` Service (`30080`):** Exposes an application directly on every worker node's IP at a static port (`30000–32767`).
2. **`ClusterIP` + `Traefik Ingress` (`80`):** Uses Layer 7 HTTP hostname (`kubelab.local`) and URL path (`/hello`) routing through K3s's built-in **Traefik Ingress Controller**.

---

## Architecture Overview

```text
                       External User (Host / LAN)
                         │                    │
       http://<Node-IP>:30080       http://<Node-IP>/hello/
       (Layer 4 NodePort)           (Header: Host: kubelab.local)
                         │                    │
                         ▼                    ▼
              ┌──────────────────┐  ┌──────────────────────┐
              │ external-nodeport│  │   Traefik Ingress    │
              │  -svc (:30080)   │  │ (Layer 7 HTTP Proxy) │
              └────────┬─────────┘  └──────────┬───────────┘
                       │                       │
                       │            ┌──────────▼───────────┐
                       │            │ external-clusterip   │
                       │            │     -svc (:80)       │
                       │            └──────────┬───────────┘
                       │                       │
                       └───────────┬───────────┘
                                   ▼
                 ┌───────────────────────────────────┐
                 │     external-web-deploy (2x)      │
                 │  Pod 1 (:8080)  │  Pod 2 (:8080)  │
                 └───────────────────────────────────┘
```

### How Both Methods Differ
| Feature | `NodePort` (`30080`) | `ClusterIP` + `Ingress` (`80`) |
| :--- | :--- | :--- |
| **OSI Layer** | Layer 4 (Transport — TCP/UDP) | Layer 7 (Application — HTTP/HTTPS) |
| **Access URL** | `http://172.28.0.11:30080` | `curl -L -H "Host: kubelab.local" http://172.28.0.11/hello` |
| **Routing Logic** | Forwards all TCP traffic on port `30080` straight to backend Pods | Inspects HTTP `Host` header (`kubelab.local`) and path (`/hello`) |
| **Cross-Node Reachability** | Works on **every** node IP (`172.28.0.10–13`), even nodes without local Pods | Works on **every** node IP via K3s's `svclb-traefik` DaemonSet |

---

## Prerequisites

- A running Kubernetes cluster (verified on a 4-node static-IP K3s cluster: `floci-control-plane` `172.28.0.10`, `floci-worker-1` `172.28.0.11`, `floci-worker-2` `172.28.0.12`, `floci-worker-3` `172.28.0.13`).
- Built-in **Traefik Ingress Controller** active in `kube-system` (included by default in K3s).
- `kubectl` and `curl` installed on the host machine.

---

## Step 1: Create the Demo Directory and Manifest

Create a working folder and save the manifest as `external-nodeport-ingress-demo.yaml`:

```bash
mkdir -p ~/floci-gcp/KubeLab/external-access
cd ~/floci-gcp/KubeLab/external-access

cat << 'EOF' > external-nodeport-ingress-demo.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: external-web-deploy
  namespace: default
spec:
  replicas: 2
  selector:
    matchLabels:
      app: external-web
  template:
    metadata:
      labels:
        app: external-web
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
              mkdir -p /www/hello
              echo "External Access OK -> Pod: $(hostname) (IP: $(hostname -i))" > /www/index.html
              echo "Ingress Path /hello OK -> Pod: $(hostname) (IP: $(hostname -i))" > /www/hello/index.html
              httpd -f -p 8080 -h /www
---
# 1. NodePort Service: Exposes the app directly on every node's IP at port 30080
apiVersion: v1
kind: Service
metadata:
  name: external-nodeport-svc
  namespace: default
spec:
  type: NodePort
  selector:
    app: external-web
  ports:
    - protocol: TCP
      port: 80
      targetPort: 8080
      nodePort: 30080
---
# 2. ClusterIP Service: Internal backend target for Traefik Ingress
apiVersion: v1
kind: Service
metadata:
  name: external-clusterip-svc
  namespace: default
spec:
  type: ClusterIP
  selector:
    app: external-web
  ports:
    - protocol: TCP
      port: 80
      targetPort: 8080
---
# 3. Ingress Rule: Routes HTTP Host + Path traffic via Traefik
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: external-web-ingress
  namespace: default
spec:
  rules:
    - host: kubelab.local
      http:
        paths:
          - path: /hello
            pathType: Prefix
            backend:
              service:
                name: external-clusterip-svc
                port:
                  number: 80
EOF
```

### What Each Resource Does
- **`external-web-deploy`:** Runs 2 replicas of `busybox:1.36` with `httpd` listening on port `8080`. Each Pod creates `/www/index.html` (for root `/` requests) and `/www/hello/index.html` (for `/hello` requests) stamped with its own Pod name and Pod IP.
- **`external-nodeport-svc`:** Opens port `30080` across all nodes and forwards traffic to port `8080` on matching Pods.
- **`external-clusterip-svc`:** Provides a stable internal `ClusterIP` endpoint for Traefik to forward traffic to.
- **`external-web-ingress`:** Instructs Traefik to route requests matching `Host: kubelab.local` and path `/hello` to `external-clusterip-svc:80`.

---

## Step 2: Deploy and Inspect Resources

Apply the manifest and verify that the Deployment, Services, Endpoints, Ingress, and Pods are healthy:

```bash
kubectl apply -f external-nodeport-ingress-demo.yaml
kubectl get svc,endpoints,ingress,pods -o wide
```

**Expected Output:**
- Both `external-clusterip-svc` and `external-nodeport-svc` show both backend Pod IPs on port `:8080` under `ENDPOINTS`.
- `ingress.networking.k8s.io/external-web-ingress` shows `CLASS: traefik`, `HOSTS: kubelab.local`, and all node IPs (`172.28.0.10`–`172.28.0.13`) on port `80`.
- Both `external-web-deploy-*` Pods show `1/1 Running`.

---

## Step 3: Verify `NodePort` External Access (`30080`)

Send HTTP requests directly from your host machine to port `30080` on multiple worker node IPs:

```bash
curl http://172.28.0.11:30080
curl http://172.28.0.12:30080
curl http://172.28.0.13:30080
```

**Expected Output:**
```text
External Access OK -> Pod: external-web-deploy-6db4c78f6-x78qv (IP: 10.42.1.8)
External Access OK -> Pod: external-web-deploy-6db4c78f6-nzhhr (IP: 10.42.3.7)
```

> **Key Takeaway:** Even hitting `172.28.0.12:30080` (`floci-worker-2`, which hosts zero backend Pods) succeeds because `kube-proxy` opens port `30080` on every node and forwards packets over the CNI overlay to a healthy Pod on `worker-1` or `worker-3`.

---

## Step 4: Verify `Traefik Ingress` Routing (`kubelab.local/hello`)

Test Layer 7 hostname and path routing through Traefik on port `80` using `-H "Host: kubelab.local"` and `-L` (follow redirects):

```bash
curl -L -H "Host: kubelab.local" http://172.28.0.11/hello
curl -L -H "Host: kubelab.local" http://172.28.0.12/hello
curl -L -H "Host: kubelab.local" http://172.28.0.13/hello
```

**Expected Output:**
```text
Ingress Path /hello OK -> Pod: external-web-deploy-6db4c78f6-x78qv (IP: 10.42.1.8)
```

### Verify Layer 7 Filtering (`404 Not Found` on Unmatched Requests)
1. **Requesting root `/` without `/hello`:**
   ```bash
   curl -i -H "Host: kubelab.local" http://172.28.0.11/
   ```
   Returns `HTTP/1.1 404 Not Found` because the Ingress rule only matches `/hello`.
2. **Requesting `/hello` without the `Host: kubelab.local` header:**
   ```bash
   curl -i -L http://172.28.0.11/hello
   ```
   Returns `HTTP/1.1 404 Not Found` because Traefik enforces the `kubelab.local` host rule.

---

## Troubleshooting Notes

- **`strict decoding error: unknown field "spec.ports[0].targetport"`:** Kubernetes YAML keys are case-sensitive. Always use camelCase **`targetPort: 8080`** (capital `P`).
- **Empty output when running `curl -H "Host: kubelab.local" http://172.28.0.11/hello` without `-L`:** Because `/hello` is a directory (`/www/hello/`), BusyBox `httpd` responds with an `HTTP/1.1 301 Moved Permanently` redirect (`Location: /hello/`). Always pass **`-L`** (`--location`) or append a trailing slash (`/hello/`).
- **`404 page not found` when omitting `/hello`:** `NodePort` (`:30080`) maps directly to `/` on the backend container, whereas `Ingress` (`:80`) only matches paths explicitly listed under `spec.rules[].http.paths`.

---

## Step 5: Cleanup

Remove all demo resources when finished:

```bash
kubectl delete -f external-nodeport-ingress-demo.yaml
```
