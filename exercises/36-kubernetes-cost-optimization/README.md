# Exercise 36 — Kubernetes cost optimization

Most Kubernetes clusters waste money the same way: every Deployment asks
for far more CPU and memory than it uses, and nobody ever checks. A pod
that requests 2 CPUs but uses 0.05 locks capacity other workloads could
use, and on a cloud node pool that locked capacity is a real bill. This
exercise makes the waste visible, then fixes it with the four tools that
matter: honest requests and limits, namespaces guarded by quotas, the
Vertical Pod Autoscaler for recommendations, and a cost dashboard
(Kubecost) so the numbers stay visible after the exercise ends.

You deploy the same demo app twice: once deliberately over-provisioned,
once right-sized, and compare what each one costs the cluster. Nothing
here needs a cloud account — the lab runs on kind, and the "cost" is
measured in requested CPU and memory, which is exactly what a cloud
provider bills you for.

## What you will learn

- Why Kubernetes bills on **requests**, not usage, and how to see the gap
  with `kubectl top`.
- How to pick sane requests and limits, and what happens when a container
  hits each one (CPU throttling vs OOMKill).
- `LimitRange` defaults and `ResourceQuota` guardrails per namespace.
- The Vertical Pod Autoscaler in recommendation mode: let it watch real
  usage and tell you the right numbers before you trust it to apply them.
- Horizontal Pod Autoscaler on CPU so a right-sized Deployment still
  scales under load.
- Kubecost: a cost dashboard for the whole cluster, with per-namespace
  and per-workload breakdowns.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`
- `helm` (only for the optional Kubecost step; the rest of the lab works
  without it)
- A machine that can run kind (the scripts do not need a cloud account)

## Steps

### 1. Create the cluster and deploy both versions of the app

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-cost`, builds the demo image,
installs metrics-server (so `kubectl top` and the HPA work), applies the
lab manifests, and installs the Vertical Pod Autoscaler in recommendation
mode:

| File | What it does |
| --- | --- |
| `manifests/00-namespace.yaml` | `cost-demo` namespace |
| `manifests/01-limitrange.yaml` | Default requests/limits for pods that set none |
| `manifests/02-resourcequota.yaml` | Caps total requests in the namespace |
| `manifests/03-deployment-wasteful.yaml` | Demo app, 3 replicas, 2 CPU / 2 Gi per pod |
| `manifests/04-deployment-rightsized.yaml` | Same app, 3 replicas, 100 m CPU / 128 Mi per pod |
| `manifests/05-vpa.yaml` | VPA watching the right-sized Deployment (recommendation mode) |
| `manifests/06-hpa.yaml` | HPA scaling the right-sized Deployment on CPU |

### 2. See the waste

```bash
kubectl top pods -n cost-demo
kubectl describe quota -n cost-demo
./scripts/rightsize.sh
```

`kubectl top` shows what the pods actually use. `rightsize.sh` puts
requests and usage side by side and prints the suggested request for
each workload (a common rule of thumb: the 95th percentile of usage,
plus a small headroom margin). Compare the wasteful Deployment with the
right-sized one: same app, same traffic, very different footprint.

### 3. Generate some load and watch it move

```bash
kubectl port-forward svc/demo-rightsized -n cost-demo 8080:8080
curl "http://localhost:8080/work?cpu_seconds=5&mb=64"
```

While load is running, watch the numbers change:

```bash
kubectl top pods -n cost-demo
kubectl get hpa -n cost-demo -w
```

The HPA scales the right-sized Deployment up when CPU passes 50% of
its request. The wasteful Deployment barely notices the same load,
because its request is so large that 5 seconds of busy CPU is a rounding
error — that is the waste, in one number.

### 4. Read the VPA recommendations

```bash
kubectl get vpa demo-rightsized -n cost-demo \
  -o jsonpath='{.status.recommendation.containerRecommendations[0]}'
```

Give it a few minutes of traffic first; the recommender needs history
before it suggests anything. The recommendation is the number you would
put in `resources.requests` — compare it with what the Deployment
currently asks for.

### 5. Try the guardrails

The quota caps the namespace at 6 CPUs and 6 Gi of requested memory.
Try to deploy something that breaks it:

```bash
kubectl apply -f manifests/03-deployment-wasteful.yaml
```

It already exists, so instead try a third copy under a new name and
watch the API server refuse it. Then try a pod with no resources at
all — the LimitRange fills in defaults, so it is never truly
unbounded.

### 6. Run the checks

```bash
./scripts/test.sh
```

It verifies both Deployments are available, the quota and LimitRange
are in place, the HPA exists, VPA has produced a recommendation, and
the right-sized Deployment requests at least 10x less CPU than the
wasteful one for the same app.

### 7. (Optional) Install Kubecost

If `helm` is installed, `setup.sh` already tried to install Kubecost.
Open it with:

```bash
kubectl port-forward svc/kubecost-cost-analyzer -n kubecost 9090:9090
```

Then open <http://localhost:9090> and look at Allocations: cost per
namespace, per workload, per day. Kubecost needs about 15 minutes of
metrics before its numbers settle, so leave the cluster running and
come back to it.

## Tasks

1. **Do the maths.** `rightsize.sh` prints requested CPU for both
   Deployments. If a cloud node costs the same whatever runs on it, how
   many copies of the right-sized Deployment fit in the capacity the
   wasteful one locks up? What does that mean for a real monthly bill?
2. **Find the OOMKill line.** Lower the right-sized Deployment's memory
   limit to 32 Mi, then hit `/work?mb=128` a few times. What happens to
   the pod? Now raise the limit back and explain the difference between
   a limit that is too low and a request that is too high.
3. **CPU throttle check.** Set the right-sized Deployment's CPU limit
   to 50 m and run `/work?cpu_seconds=10`. Time the response. What does
   throttling do to latency, and why is a CPU limit usually the wrong
   place to be strict?
4. **Turn VPA to auto — carefully.** Change the VPA `updateMode` from
   `Off` to `Auto` and watch what it does to the Deployment. Why is
   recommendation mode the safer default, and what breaks if VPA and
   HPA both try to manage the same Deployment?
5. **Write the quota for a real team.** The lab quota is 6 CPU / 6 Gi.
   Draft a quota for a team running 5 services, each needing 3 replicas
   at 250 m CPU / 256 Mi. How much headroom do you leave, and what do
   you do when a team hits the quota in production?

## Cleanup

```bash
kind delete cluster --name lab-cost
```

## Notes

- Requests are what the scheduler uses to place pods and what you pay
  for on a cloud node pool. Limits are what the kernel enforces. A pod
  that requests 2 CPUs and uses 0.05 still costs you 2 CPUs.
- Memory limits are a hard wall: exceed one and the kernel kills the
  container (OOMKilled). CPU limits are a soft throttle: exceed one and
  the container just runs slower. That asymmetry is why memory limits
  deserve more care than CPU limits.
- VPA and HPA must not both manage the same resource on the same
  workload. The usual split is VPA for requests (sizing) and HPA for
  replica count, or VPA in recommendation mode only.
- Kubecost's numbers on kind are estimates from node prices, not a real
  cloud bill — the shape of the breakdown is what matters, not the
  dollar figure.
