# Local Multi-Node Kubernetes (Floci GKE) Lab with MetalLB & Cloudflare Tunnel

This guide documents how to set up a multi-node local Kubernetes lab using **Floci GCP (k3s in Docker)** on Linux, add a dedicated worker node, expose `LoadBalancer` services locally with **MetalLB**, and securely publish endpoints to the internet using **Cloudflare Tunnel (`cloudflared`)**.

---

## 1. Why Experiment Locally Instead of Directly on Online GCP?

Running Kubernetes and load-balancing experiments locally on Linux before deploying to Google Cloud Platform (GCP) offers major cost, speed, and architectural advantages:

| Aspect | Local Lab (Floci + k3s + MetalLB + Cloudflare) | Online GCP (GKE + Cloud Load Balancing) |
| :--- | :--- | :--- |
| **Load Balancer Cost** | **$0/month** (MetalLB + Cloudflare Quick Tunnel are free) | **~$18.25+/month** minimum for 1 forwarding rule (~$0.025/hr) + data processing fees (not covered by Always Free tier) |
| **Compute & Control Plane Cost** | **$0/month** (runs on local Linux Docker containers) | Control plane has a $74.40/mo free credit (1 zonal/Autopilot cluster), but **worker node VMs are billed per hour** |
| **Iteration Speed** | **Instant** (add/drain worker nodes, reset clusters, or test manifests in seconds) | **Minutes** per cluster/node-pool creation, upgrade, or deletion |
| **Router / CGNAT Friendly** | Works behind home routers and ISP CGNAT without opening firewall ports | Requires managing VPC firewall rules, static external IPs, and IAM permissions |
| **Safe Experimentation** | Zero risk of surprise cloud bills if a LoadBalancer or cluster is left running overnight | Forgetting to delete a `LoadBalancer` service or node pool continues billing until destroyed |

---

## 2. Cluster Architecture Overview

* **Master / Control-Plane Node (`7814894b334a` / `172.17.0.3`):** Runs embedded `kube-apiserver`, `kube-scheduler`, `kube-controller-manager`, and SQLite state DB inside a single `k3s server` Docker container.
* **Worker Node (`floci-worker-1` / `172.17.0.4`):** A second `k3s agent` Docker container joined to the control plane, labeled with `node-role.kubernetes.io/worker=true`.
* **Docker Bridge Network (`172.17.0.0/16`):** Shared Layer-2 network connecting the Linux host, master node, worker node, and MetalLB IPs.
* **MetalLB (`172.17.255.200–172.17.255.250`):** Provides local Layer-4 `LoadBalancer` external IPs on the `172.17.0.0/16` subnet.
* **Cloudflare Tunnel (`cloudflared`):** Bridges inbound public HTTPS traffic from Cloudflare's edge (`*.trycloudflare.com`) directly to the local MetalLB IP (`172.17.255.200:80`).

---

## 3. Step-by-Step Setup

### Step A: Add a Dedicated Worker Node (`floci-worker-1`)

Floci starts a single control-plane k3s container by default. To experiment with master-to-worker scheduling, taints, and node drains:

1. **Retrieve the cluster join token from the control-plane container:**
   ```bash
   NODE_TOKEN=$(sudo docker exec 7814894b334a cat /var/lib/rancher/k3s/server/node-token)
   ```

2. **Start the `k3s agent` worker container:**
   ```bash
   sudo docker run -d --name floci-worker-1 \
     --hostname floci-worker-1 \
     --privileged \
     --cgroupns=host \
     -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
     -e K3S_URL=https://172.17.0.3:6443 \
     -e K3S_TOKEN=$NODE_TOKEN \
     rancher/k3s:v1.34.1-k3s1 agent
   ```
   *(Note: If recreating a previously deleted worker with the same hostname, clear its stale password secret first: `kubectl delete secret floci-worker-1.node-password.k3s -n kube-system`.)*

3. **Assign the `worker` role label from the control plane:**
   ```bash
   kubectl label node floci-worker-1 node-role.kubernetes.io/worker=true
   kubectl get nodes -o wide
   ```

---

### Step B: Install & Configure MetalLB (Local Load Balancer)

#### What MetalLB Is Used For
In cloud GKE, creating a `Service` with `type: LoadBalancer` provisions a Google Cloud Load Balancer. Because Floci disables k3s's built-in ServiceLB, `LoadBalancer` services stay `<pending>` locally. **MetalLB** watches for `type: LoadBalancer` services and assigns them real IP addresses from your Docker bridge network (`172.17.255.200–250`) using Layer-2 ARP announcements so your Linux host can reach them directly.

#### Installation Steps
1. **Verify your node subnet (`172.17.0.0/16`):**
   ```bash
   kubectl get nodes -o wide
   ```

2. **Clone and apply the MetalLB v0.14.9 native manifest:**
   ```bash
   rm -rf /tmp/metallb
   URL=$(printf "%s://%s/%s/%s.git" "https" "github.com" "metallb" "metallb")
   git clone --depth 1 --branch v0.14.9 "$URL" /tmp/metallb
   kubectl apply -f /tmp/metallb/config/manifests/metallb-native.yaml
   ```

3. **Wait for the MetalLB `controller` and `speaker` pods to become ready:**
   ```bash
   kubectl wait --namespace metallb-system \
     --for=condition=ready pod \
     --selector=app=metallb \
     --timeout=90s
   ```

4. **Configure the `IPAddressPool` and `L2Advertisement` matching `172.17.0.0/16`:**
   ```bash
   cat <<EOF | kubectl apply -f -
   apiVersion: metallb.io/v1beta1
   kind: IPAddressPool
   metadata:
     name: floci-pool
     namespace: metallb-system
   spec:
     addresses:
     - 172.17.255.200-172.17.255.250
   ---
   apiVersion: metallb.io/v1beta1
   kind: L2Advertisement
   metadata:
     name: floci-l2
     namespace: metallb-system
   EOF
   ```

5. **Verify MetalLB components:**
   ```bash
   kubectl get pods -n metallb-system
   ```

#### Test MetalLB with a Sample Service
```bash
kubectl create deployment nginx-lb --image=nginx:alpine
kubectl expose deployment nginx-lb --port=80 --type=LoadBalancer
kubectl get svc nginx-lb -o wide
curl -I http://172.17.255.200
```

---

### Step C: Install & Run Cloudflare Tunnel (`cloudflared`)

#### What Cloudflare Tunnel Is Used For
MetalLB IPs (`172.17.255.200`) live on a private Docker bridge network accessible only from your local Linux machine—inbound internet traffic is blocked by Docker NAT, your home router firewall, and ISP CGNAT. **`cloudflared`** creates an encrypted outbound QUIC/TLS tunnel from your Linux host to Cloudflare's edge network, generating a public `https://*.trycloudflare.com` URL that forwards external internet requests directly to `http://172.17.255.200:80`.

#### Installation Steps
1. **Download and install the `cloudflared` `.deb` package on Ubuntu/Debian Linux:**
   ```bash
   URL=$(printf "%s://%s/%s/%s/%s/%s/%s/%s" "https" "github.com" "cloudflare" "cloudflared" "releases" "latest" "download" "cloudflared-linux-amd64.deb")
   curl -fSL -o cloudflared.deb "$URL"
   sudo dpkg -i cloudflared.deb
   rm -f cloudflared.deb
   cloudflared --version
   ```

2. **Start a Quick Tunnel pointing to your MetalLB LoadBalancer IP:**
   ```bash
   cloudflared tunnel --url http://172.17.255.200:80
   ```
   * Copy the generated `https://<random-words>.trycloudflare.com` URL from the terminal output.
   * Keep this terminal tab open while testing (closing it stops the tunnel).

3. **Optional: Run the Tunnel in the Background:**
   ```bash
   nohup cloudflared tunnel --url http://172.17.255.200:80 > /tmp/tunnel.log 2>&1 &
   sleep 5 && grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' /tmp/tunnel.log | head -n 1
   ```
   To stop a background tunnel later:
   ```bash
   pkill -f cloudflared
   ```

---

## 4. Security Notes for Quick Tunnels

* **Encrypted & Private Origin:** Traffic is encrypted end-to-end via TLS/QUIC, and your home/ISP public IP address remains hidden behind Cloudflare's edge.
* **Publicly Discoverable URL:** Newly issued `*.trycloudflare.com` subdomains appear in public Certificate Transparency logs and have no authentication layer by default. Use Quick Tunnels only for stateless demos and testing—never expose unauthenticated admin dashboards or databases, and stop `cloudflared` when finished.

---

## 5. Next Steps (Planned)

* Install **NGINX Ingress Controller** (backed by MetalLB `172.17.255.200`) to act as a Layer-7 External HTTP(S) Load Balancer.
* Deploy multiple backend microservices (`/` frontend and `/api` backend) and test path-based routing and worker-node scheduling.
