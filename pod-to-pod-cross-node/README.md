# Demo: Pods Communicating Across Different Nodes in Kubernetes

This project demonstrates how **two separate Pods scheduled onto different worker nodes** communicate transparently over the **cluster's CNI overlay network** (K3s Flannel VXLAN) using a **ClusterIP Service** (`cross-web-svc`) and **direct Pod IP routing**—preserving source Pod IPs across node boundaries without NAT.

---

## 1. Architecture & Packet Flow Overview

In Kubernetes, every Pod receives its own cluster-wide IP address (`10.42.x.x`), and the CNI plugin connects all nodes into a flat virtual network:

* **Backend Pod (`cross-web-pod`):** Runs `nginx:alpine` on port `80`, pinned to **Worker Node 1** (`floci-worker-1`, subnet `10.42.1.0/24`).
* **Service (`cross-web-svc`):** A `ClusterIP` Service matching `app: cross-node-web` that registers `cross-web-svc.default.svc.cluster.local` in CoreDNS.
* **Client Pod (`cross-client-pod`):** Runs `busybox:1.36`, pinned to **Worker Node 2** (`floci-worker-3`, subnet `10.42.5.0/24`), sending HTTP GET requests to `http://cross-web-svc` every 10 seconds.

### How Traffic Travels Across Worker Nodes

| Step | Component / Layer | What Happens |
| :--- | :--- | :--- |
| **1. DNS Resolution** | CoreDNS | `cross-client-pod` resolves `cross-web-svc` to its virtual `ClusterIP` (`10.43.x.x`). |
| **2. Service DNAT** | `kube-proxy` (iptables/nftables) | Translates the destination IP from `10.43.x.x` to `cross-web-pod`'s real Pod IP (`10.42.1.x`). |
| **3. Overlay Tunnel** | Flannel VXLAN (`flannel.1`, UDP `8472`) | Encapsulates the Pod packet inside a node-to-node UDP packet and sends it across the host/Docker network. |
| **4. Pod Delivery** | Remote Flannel + `cni0` bridge | Decapsulates the packet on the target node and delivers it to `cross-web-pod` via its `veth` interface—preserving the client's true Pod IP (`10.42.5.4`). |

### Why Volumes (`emptyDir`) Are Not Used Here

* `emptyDir` is scoped strictly to a **single Pod on a single node**; two Pods on separate nodes cannot share an `emptyDir` volume.
* This demo uses **network-only HTTP communication**, with `cross-web-pod` serving Nginx's built-in welcome page.

---

## 2. Prerequisites

* A Kubernetes / K3s cluster with **at least two `Ready` worker nodes**.
* `kubectl` configured to access the cluster.

Verify your worker nodes and copy their exact `kubernetes.io/hostname` labels:

```bash
kubectl get nodes -o wide
```

*(Example nodes used in this guide: `floci-worker-1` and `floci-worker-3`.)*

---

## 3. Step 1: Create the Manifest (`pods-cross-node-demo.yaml`)

Save the following manifest as `pods-cross-node-demo.yaml` (replace `floci-worker-1` and `floci-worker-3` if your worker node names differ):

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: cross-web-pod
  namespace: default
  labels:
    app: cross-node-web
spec:
  nodeSelector:
    kubernetes.io/hostname: floci-worker-1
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
  name: cross-web-svc
  namespace: default
spec:
  selector:
    app: cross-node-web
  ports:
    - protocol: TCP
      port: 80
      targetPort: 80
---
apiVersion: v1
kind: Pod
metadata:
  name: cross-client-pod
  namespace: default
  labels:
    app: cross-node-client
spec:
  nodeSelector:
    kubernetes.io/hostname: floci-worker-3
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
            echo "[$(date)] Cross node call to cross-web-svc -> $(wget -qO- http://cross-web-svc | grep -o '<title>.*</title>')"
            sleep 10
          done
```

### Key Manifest Details

* **`nodeSelector`:** Forces `cross-web-pod` onto `floci-worker-1` and `cross-client-pod` onto `floci-worker-3` so traffic is guaranteed to cross worker nodes.
* **`Service` (`cross-web-svc`):** Selects `app: cross-node-web` (`cross-web-pod`) and excludes `app: cross-node-client` (`cross-client-pod`).
* **`command` & `args`:** Indented inside `spec.containers[]` to run a continuous loop fetching `http://cross-web-svc` every 10 seconds and extracting `<title>Welcome to nginx!</title>`.

---

## 4. Step 2: Deploy the Demo

Apply the manifest to your cluster:

```bash
kubectl apply -f pods-cross-node-demo.yaml
```

---

## 5. Step 3: Verify Cross-Node Placement & Subnets

Confirm both Pods are `1/1 Running` on **two different worker nodes** with **different `/24` Pod CIDRs**:

```bash
kubectl get pods -l 'app in (cross-node-web,cross-node-client)' -o wide
```

**Expected output:**

```text
NAME               READY   STATUS    RESTARTS   AGE   IP          NODE             NOMINATED NODE   READINESS GATES
cross-client-pod   1/1     Running   0          35s   10.42.5.4   floci-worker-3   <none>           <none>
cross-web-pod      1/1     Running   0          35s   10.42.1.2   floci-worker-1   <none>           <none>
```

Check that `cross-web-svc` points to `cross-web-pod`'s IP endpoint:

```bash
kubectl get endpoints cross-web-svc
```

---

## 6. Step 4: Verify Cross-Node Communication

### A. Check Client Logs (Service DNS Across Nodes)

```bash
kubectl logs cross-client-pod
```

**Expected output:**

```text
[Wed Dec 23 06:44:44 UTC 2026] Cross node call to cross-web-svc -> <title>Welcome to nginx!</title>
[Wed Dec 23 06:44:54 UTC 2026] Cross node call to cross-web-svc -> <title>Welcome to nginx!</title>
[Wed Dec 23 06:45:04 UTC 2026] Cross node call to cross-web-svc -> <title>Welcome to nginx!</title>
```

### B. Check Backend Nginx Logs (Confirm Source Pod IP Preservation)

```bash
kubectl logs cross-web-pod
```

**Expected output:**

```text
10.42.5.4 - - [23/Dec/2026:06:44:44 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
10.42.5.4 - - [23/Dec/2026:06:44:54 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
```

Notice Nginx logs `10.42.5.4` (the remote client Pod's IP on `floci-worker-3`) rather than a node IP—confirming flat Pod-to-Pod routing without SNAT.

### C. Test Direct Cross-Node Pod-IP Access (Bypassing the Service)

```bash
WEB_IP=$(kubectl get pod cross-web-pod -o jsonpath='{.status.podIP}')
kubectl exec cross-client-pod -- wget -qO- http://$WEB_IP | grep -o '<title>.*</title>'
```

**Expected output:**

```text
<title>Welcome to nginx!</title>
```

---

## 7. Step 5: Troubleshooting Notes

* **Worker node shows `NotReady` or stops shortly after creation (K3s-in-Docker labs):**
  * Check `docker ps -a` and `crontab -l` on the host—if a scheduled node autoscaler script (such as `floci-node-autoscaler.sh`) is running every minute, temporarily comment out its cron entry while running multi-node experiments.
  * When adding K3s worker containers on cgroup v2 hosts, use `--privileged --restart=unless-stopped --tmpfs /run --tmpfs /var/run` with a single explicit control-plane IP (`K3S_URL="https://<server-ip>:6443"`).
* **Inspect containers inside any Pod:**
  ```bash
  kubectl get pods -o custom-columns="POD:.metadata.name,CONTAINERS:.spec.containers[*].name,READY:.status.containerStatuses[*].ready"
  ```

---

## 8. Step 6: Clean Up

Delete the cross-node demo Pods and Service:

```bash
kubectl delete -f pods-cross-node-demo.yaml
```
