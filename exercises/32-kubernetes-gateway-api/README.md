# Exercise 32 — Kubernetes Gateway API

Route traffic into the cluster with the [Gateway API](https://gateway-api.sigs.k8s.io/),
the Kubernetes-native successor to Ingress. One `Gateway` resource owns the
listeners, `HTTPRoute` resources own the routing rules, and an implementation
(here: [Envoy Gateway](https://gateway.envoyproxy.io/)) does the actual
proxying. The demo app runs in two versions so you can see routing decisions
in the responses.

## What you will learn

- The three Gateway API roles: infrastructure provider (`GatewayClass`),
  cluster operator (`Gateway`), application developer (`HTTPRoute`).
- Header-based, path-based and weighted (canary) routing in a single route.
- How a Gateway implementation provisions its own proxy Service.
- Why Gateway API replaces Ingress: typed, extensible, and portable across
  implementations instead of annotation soup.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`
- A machine that can run kind (the scripts do not need a cloud account)

## Steps

### 1. Create the cluster and install the stack

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-gateway`, builds the demo image,
installs the Gateway API CRDs (v1.3.0) and Envoy Gateway (v1.3.1), then
applies the lab manifests:

| File | What it does |
| --- | --- |
| `manifests/00-namespace.yaml` | `gateway-demo` namespace |
| `manifests/03-apps.yaml` | `demo-v1` and `demo-v2` Deployments + Services |
| `manifests/01-gateway.yaml` | `Gateway` with one HTTP listener on port 80 |
| `manifests/02-httproute.yaml` | Routing rules (header, path, canary) |

### 2. Expose the proxy locally

Envoy Gateway creates a `LoadBalancer` Service for the Gateway. kind has no
cloud load balancer, so port-forward it:

```bash
SVC=$(kubectl get svc -n envoy-gateway-system \
  -l gateway.envoyproxy.io/owning-gateway-name=web-gateway \
  -o jsonpath='{.items[0].metadata.name}')
kubectl port-forward -n envoy-gateway-system "svc/$SVC" 8080:80
```

### 3. Try the routes

```bash
# Default: canary split, ~90% v1 / ~10% v2
curl http://localhost:8080/

# Header routing: always v2
curl -H "X-Version: v2" http://localhost:8080/

# Path routing: /api/* always goes to v2
curl http://localhost:8080/api/status
```

Each response is JSON with the serving `version`, pod name and path, so you
can see exactly which backend answered.

### 4. Run the checks

```bash
./scripts/test.sh
```

It hits `/` 20 times and asserts both versions appear (canary), then asserts
the header and path rules always return v2.

## Tasks

1. **Read the route.** Open `manifests/02-httproute.yaml` and explain why
   rule order matters: what would happen if the canary rule came first?
2. **Shift the canary.** Change the weights to 50/50, re-apply, and re-run
   `test.sh`. How do the counts change?
3. **Add a rule.** Route `POST /api/*` to v1 and `GET /api/*` to v2 using
   a `method` match. Verify with `curl -X POST`.
4. **Inspect the Gateway status.** `kubectl get gateway -n gateway-demo` and
   `kubectl describe httproute web -n gateway-demo`. What does the
   `Programmed` condition mean, and what happens to it if you delete the
   Gateway?
5. **Compare with Ingress.** Exercise 19 used Ingress + cert-manager. List
   two things Gateway API expresses natively that Ingress could only do with
   annotations.

## Cleanup

```bash
kind delete cluster --name lab-gateway
```

## Notes

- The Gateway API CRDs installed here are the standard channel (v1.3.0);
  Envoy Gateway v1.3.1 bundles the same CRDs, so applying both is safe.
- `kubectl get gatewayclass` shows the `envoy` class created by the
  Envoy Gateway install. Any `Gateway` referencing it gets a managed Envoy
  proxy Deployment + Service in `envoy-gateway-system`.
