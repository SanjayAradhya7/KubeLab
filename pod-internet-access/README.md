# Pods Accessing the Internet (Outbound Egress & SNAT)

This demo project demonstrates how a Pod inside a Kubernetes cluster resolves external DNS names and reaches the public internet over HTTPS using **CoreDNS forwarding** and **Source NAT (SNAT / IP Masquerading)**.

---

## Architecture Overview

```text
┌─────────────────────────────────────────────────────────────────────────┐
│ Host VM (deep-matrix) — Public Egress IP: 223.185.133.208               │
│                                                                         │
│  ┌───────────────────────────────────────────────────────────────────┐  │
│  │ Worker Node (floci-worker-3) — Node IP: 172.28.0.13               │  │
│  │                                                                   │  │
│  │  ┌─────────────────────────────────────────────────────────────┐  │  │
│  │  │ egress-client-pod (curlimages/curl)                         │  │  │
│  │  │ Pod Internal CNI IP: 10.42.3.9                              │  │  │
│  │  └──────────────────────────────┬──────────────────────────────┘  │  │
│  │                                 │ 1. Outbound HTTPS               │  │
│  │                                 ▼    (Src: 10.42.3.9)             │  │
│  │                      [ Flannel SNAT / MASQUERADE ]                │  │
│  │                                 │ 2. Node IP Translation          │  │
│  └─────────────────────────────────┼─────────────────────────────────┘  │
│                                    ▼    (Src: 172.28.0.13)              │
│                         [ Docker Bridge NAT ]                           │
│                                    │ 3. Host VM Public IP Translation   │
└────────────────────────────────────┼────────────────────────────────────┘
                                     ▼    (Src: 223.185.133.208)
                 Public Internet (ifconfig.me / httpbin.org)
```

### How Outbound Internet Traffic Flows
1. **External DNS Resolution (CoreDNS):** When `egress-client-pod` requests `https://ifconfig.me` or `https://httpbin.org`, Kubernetes CoreDNS (`10.43.0.10:53`) sees that the domain is external and forwards the DNS lookup to upstream resolvers.
2. **Pod-to-Node SNAT (Flannel CNI):** Because `10.42.3.9` is a private cluster-only CNI IP, the worker node's `iptables`/`nftables` `MASQUERADE` rule translates the packet's source IP to the worker node's IP (`172.28.0.13`).
3. **Node-to-Internet NAT (Host VM):** The host VM translates `172.28.0.13` to its public internet IP (`223.185.133.208`), allowing external servers to route HTTP responses back to the Pod.

---

## Prerequisites

- A running Kubernetes cluster with outbound internet access (verified on K3s v1.34.1+k3s1).
- `kubectl` configured and connected to your cluster.

---

## Step 1: Create the Demo Directory and Manifest

Create a working folder and save the manifest below as `pod-internet-access-demo.yaml`:

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: egress-client-pod
  namespace: default
  labels:
    app: egress-demo
spec:
  containers:
    - name: curl-client
      image: curlimages/curl:8.11.1
      resources:
        requests:
          cpu: 25m
          memory: 32Mi
      command: ["/bin/sh", "-c"]
      args:
        - |
          echo "Pod Internal IP: $(hostname -i)"
          while true; do
            echo "[$(date)] Public Egress IP -> $(curl -s --max-time 5 https://ifconfig.me) | HTTPBin Status -> $(curl -s -o /dev/null -w '%{http_code}' --max-time 5 https://httpbin.org)"
            sleep 15
          done
```

### What the Startup Command Does
- **`echo "Pod Internal IP: $(hostname -i)"`:** Prints the Pod's private CNI IP (`10.42.x.x`) once at startup so you can compare it with the public IP seen externally.
- **`curl -s --max-time 5 https://ifconfig.me`:** Queries `ifconfig.me` silently (`-s`) with a 5-second timeout (`--max-time 5`) to display the public IP address your traffic exits from.
- **`curl -s -o /dev/null -w '%{http_code}' --max-time 5 https://httpbin.org`:** Discards the HTML body (`-o /dev/null`) and prints only the HTTP status code (`200`) from `httpbin.org`.
- **`sleep 15`:** Waits 15 seconds between iterations to keep logs readable and avoid rate limiting.

---

## Step 2: Deploy the Pod

Apply the manifest and check the Pod's status, private IP, and assigned worker node:

```bash
kubectl apply -f pod-internet-access-demo.yaml
kubectl get pod egress-client-pod -o wide
```

**Expected Output:**
```text
NAME                READY   STATUS    RESTARTS   AGE   IP          NODE             NOMINATED NODE   READINESS GATES
egress-client-pod   1/1     Running   0          17s   10.42.3.9   floci-worker-3   <none>           <none>
```

---

## Step 3: Verify Outbound Internet Access & SNAT

Stream the logs from `egress-client-pod` (press `Ctrl+C` to exit):

```bash
kubectl logs -f egress-client-pod
```

**Expected Output:**
```text
Pod Internal IP: 10.42.3.9
[Sat Dec 26 11:12:00 UTC 2026] Public Egress IP -> 223.185.133.208 | HTTPBin Status -> 200
[Sat Dec 26 11:12:17 UTC 2026] Public Egress IP -> 223.185.133.208 | HTTPBin Status -> 200
[Sat Dec 26 11:12:33 UTC 2026] Public Egress IP -> 223.185.133.208 | HTTPBin Status -> 200
```

### Optional Interactive Checks
Test external DNS resolution and public API calls directly inside the running Pod:

```bash
kubectl exec egress-client-pod -- nslookup github.com
kubectl exec egress-client-pod -- curl -s https://api.github.com/zen
```

---

## Step 4: Cleanup

Delete the demo Pod when finished:

```bash
kubectl delete -f pod-internet-access-demo.yaml
```
