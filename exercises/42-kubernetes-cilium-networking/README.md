# Exercise 42: eBPF Networking with Cilium

## What you will learn

- Replace kube-proxy and the default CNI with Cilium, an eBPF-based dataplane
- Enforce **L7-aware** network policies: allow `GET /api/*` but block `POST /api/admin`
- Allow egress only to cluster DNS and the backend service (default-deny everything else)
- Observe the traffic your policies allow and drop with **Hubble**

## Prerequisites

- `kind`, `kubectl`, `helm`, `docker`
- A machine with at least 4 GB of free RAM (Cilium runs an agent on every node)
- Exercises 17 (Network Policies) and 29 (Service Mesh) help, but are not required

## Why Cilium

Classic Kubernetes NetworkPolicies only see IP addresses and ports. Cilium
runs eBPF programs inside the kernel, so it can inspect the actual HTTP
request: method, path, headers. That turns a network policy into an
application-level firewall, without a sidecar proxy on every pod.

## Setup

```bash
./scripts/setup.sh
```

The script:

1. Creates a kind cluster with `kubeProxyMode: none` and the default CNI disabled
2. Installs Cilium with Helm (kube-proxy replacement + Hubble enabled)
3. Waits for the Cilium agents to become ready
4. Builds the demo app image and loads it into the cluster
5. Deploys a `frontend` and a `backend` in the `cilium-lab` namespace

## The demo app

Two services:

- `backend` — a small Flask API with three routes:
  - `GET /healthz` — liveness probe
  - `GET /api/hello` — returns a greeting
  - `POST /api/admin` — a "dangerous" admin endpoint
- `frontend` — a pod with `curl` that you use to call the backend

## Try it

### 1. No policy yet — everything is allowed

```bash
kubectl exec -n cilium-lab deploy/frontend -- \
  curl -s -X POST http://backend:8080/api/admin -d '{}'
# works: no policy is applied yet
```

### 2. Apply the L7 policy

```bash
kubectl apply -f manifests/03-cilium-l7-policy.yaml
kubectl exec -n cilium-lab deploy/frontend -- \
  curl -s http://backend:8080/api/hello
# {"message": "hello from the backend"}

kubectl exec -n cilium-lab deploy/frontend -- \
  curl -s -o /dev/null -w '%{http_code}\n' -X POST http://backend:8080/api/admin -d '{}'
# 403 — Cilium rejected the request at layer 7
```

### 3. Apply the DNS + egress policy

```bash
kubectl apply -f manifests/04-cilium-dns-policy.yaml
kubectl exec -n cilium-lab deploy/frontend -- curl -s -m 5 https://example.com
# times out: egress to the internet is denied
kubectl exec -n cilium-lab deploy/frontend -- \
  curl -s http://backend:8080/api/hello
# still works: DNS and backend traffic are explicitly allowed
```

### 4. Watch it in Hubble

```bash
kubectl -n kube-system port-forward svc/hubble-ui 12000:80 &
# open http://localhost:12000 — filter by namespace cilium-lab
# dropped flows show up in red, allowed flows in green
```

## Tasks

1. Add a rule to the L7 policy that also allows `GET /api/status` (add the
   route to the app first, rebuild, and re-apply).
2. Write a CiliumNetworkPolicy that blocks the frontend from reaching the
   backend on any path except `/api/hello`, and verify with `curl`.
3. Use `hubble observe --verdict DROPPED` to list the flows your policies dropped.
4. Compare a dropped flow in Hubble with `kubectl get cnp -n cilium-lab -o yaml`.

## Cleanup

```bash
kind delete cluster --name cilium-lab
```

## Further reading

- [Cilium documentation](https://docs.cilium.io/)
- [Hubble observability](https://docs.cilium.io/en/stable/observability/hubble/)
- [CiliumNetworkPolicy reference](https://docs.cilium.io/en/stable/reference/kubernetes-api/ciliumnetworkpolicy/)
