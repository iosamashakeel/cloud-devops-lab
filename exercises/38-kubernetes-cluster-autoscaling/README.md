# Exercise 38 — Kubernetes cluster autoscaling with Karpenter

The Horizontal Pod Autoscaler can add replicas, but replicas need
somewhere to run. When every node is full, new pods sit in `Pending`
forever — the cluster has to grow first. That is the job of the
cluster autoscaler: watch for unschedulable pods and add nodes, then
remove nodes that are no longer needed.

This exercise compares the two ways to do it. The classic Cluster
Autoscaler works with node groups you define in advance and scales
them up and down. Karpenter, the newer approach, provisions nodes
directly from the cloud provider the moment a pod cannot be scheduled,
choosing the cheapest instance type that fits, and consolidates
under-used nodes automatically. Karpenter needs a real cloud account,
so the lab runs the trigger side on kind: you scale a bursty workload
until pods go Pending, watch the autoscaler logic decide what to do,
and simulate a scale-out by adding a node. The Karpenter and Cluster
Autoscaler manifests in this exercise are real and ready for an EKS
cluster — they are the same files you would apply there.

## What you will learn

- The two levels of Kubernetes autoscaling: HPA scales replicas,
  the cluster autoscaler scales nodes. Both have to work for traffic
  spikes to land.
- Why a pod goes `Pending` and how to read the scheduler's reason
  (`kubectl describe pod` and `kubectl get events`).
- How Karpenter decides what to provision: NodePool requirements,
  consolidation, disruption budgets, and TTL expiry.
- How the Cluster Autoscaler differs: node groups, scale-up/scale-down
  timers, and why it is slower to react.
- PodDisruptionBudgets: the guardrail that keeps a scale-down from
  taking your app offline.
- The cost angle: an idle node costs money every minute, so
  scale-down matters as much as scale-up (see exercise 36).

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`
- `helm` (only for the optional Karpenter install on a real EKS
  cluster; the kind lab does not need it)
- A machine that can run kind (the scripts do not need a cloud account)

## Steps

### 1. Create the cluster and deploy the bursty app

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-autoscale` with one control-plane
node and one worker, builds the demo image, installs metrics-server (so
`kubectl top` and the HPA work), and deploys a bursty workload:

| File | What it does |
| --- | --- |
| `manifests/00-namespace.yaml` | `autoscale-demo` namespace |
| `manifests/01-deployment-spiky.yaml` | Demo app, 2 replicas, small requests |
| `manifests/02-hpa.yaml` | HPA: 2 to 12 replicas on 50% CPU |
| `manifests/03-poddisruptionbudget.yaml` | At least 1 replica available during disruption |

The cluster starts deliberately small on purpose: one worker node can
only hold so many pods, so a real spike runs out of room fast.

### 2. Generate a spike and watch the HPA react

```bash
./scripts/scale-test.sh
```

The script port-forwards the app and hammers `/work` until the HPA
scales the Deployment up. Watch it live:

```bash
kubectl get hpa -n autoscale-demo -w
kubectl get pods -n autoscale-demo -w
```

The HPA adds replicas quickly. But replicas need capacity — keep
watching and some pods will stop at `Pending`.

### 3. See a pod go Pending and read the reason

```bash
kubectl get pods -n autoscale-demo
kubectl describe pod <pending-pod> -n autoscale-demo
kubectl get events -n autoscale-demo --sort-by=.lastTimestamp | tail -20
```

The scheduler's message is the whole story: `0/1 nodes are
available: 1 Insufficient cpu` (or memory). No autoscaler runs on
this kind cluster, so the pod waits. On a real cluster this is the
exact signal Karpenter or the Cluster Autoscaler reacts to.

### 4. Simulate a scale-out

On kind there is no cloud API to call, so the simulation is a cluster
rebuild with an extra worker — which is what an autoscaler would
trigger on a real cluster, just without the cloud API in the middle:

```bash
./scripts/scale-test.sh --scale-out
```

This recreates the cluster from `manifests/kind-config-2workers.yaml`
and redeploys the same workload. Watch the pods that were Pending
schedule within seconds:

```bash
kubectl get nodes
kubectl get pods -n autoscale-demo -w
```

The lesson is the sequence, not the mechanism: Pending pod ->
autoscaler notices -> node provisioned -> pod schedules -> HPA keeps
scaling. Karpenter does this in under a minute on AWS; the Cluster
Autoscaler typically takes several minutes because it waits for its
scale-up timers and then for the cloud node group to boot.

### 5. Scale back down and watch consolidation

Stop the load, then scale the Deployment back down:

```bash
kubectl scale deployment demo-spiky -n autoscale-demo --replicas=2
kubectl get nodes
```

On a real cluster, Karpenter's consolidation would now notice the
second node is nearly empty and drain it (respecting the PDB), while
the Cluster Autoscaler would wait out its 10-minute scale-down delay
first. On kind the node stays put — kind cannot remove a single node
from a running cluster, so the honest cleanup is a fresh
`kind delete cluster --name lab-autoscale` and a rebuild with
`setup.sh`. The lab is fast to rebuild, and that limitation is itself
worth knowing before you design a demo around node removal.

### 6. Read the Karpenter manifests

Open `manifests/04-karpenter-nodepool.yaml` and
`manifests/05-karpenter-values.yaml`. These are the files you would
apply to an EKS cluster with Karpenter installed:

- The **NodePool** says which instance types are allowed (any in the
  `c`, `m`, `r` families), which capacity types (spot first, on-demand
  as fallback), and how long a node may live (`ttl: 720h`).
- **Consolidation** is on: Karpenter continuously looks for nodes it
  can empty and replace with something cheaper.
- **Disruption budgets** cap how many nodes Karpenter may disrupt at
  once, so a consolidation wave cannot take the whole cluster down.

Compare with `manifests/06-cluster-autoscaler-values.yaml`: a node
group per availability zone, fixed min/max sizes, and timers for
scale-down. Two different philosophies for the same job.

### 7. Run the checks

```bash
./scripts/test.sh
```

It verifies the Deployment is available, the HPA exists with the
right bounds, the PDB is in place, the Karpenter manifests parse and
contain a NodePool with consolidation enabled, and that the
scale-test produced at least one Pending pod (the trigger a real
autoscaler would have acted on).

## Tasks

1. **Do the capacity maths.** One kind worker has 2 CPUs allocatable
   (roughly, after system pods). Each demo pod requests 100m CPU.
   How many replicas fit before pods go Pending? Check your answer
   against what `scale-test.sh` actually produced.
2. **HPA vs cluster autoscaler.** The HPA scaled replicas to 12 but
   the cluster only had room for 6. Which autoscaler was the
   bottleneck, and what would have happened on a real cluster if only
   the HPA existed?
3. **PDB in a scale-down.** Set the PDB `minAvailable` to 2 and
   simulate a node drain. What breaks? Why is `minAvailable: 1` the
   safer default for a 2-replica app?
4. **Spot vs on-demand.** The NodePool prefers spot capacity. What
   happens to your pods when AWS reclaims a spot instance? Which
   setting in the NodePool protects stateful or long-running work
   from that, and what would you change for a workload that cannot
   tolerate interruptions?
5. **Write the scale-down policy for a real team.** Karpenter
   consolidation is aggressive by default. Draft the NodePool
   disruption budget and TTL you would use for a production API that
   must stay up during business hours, and explain each choice.

## Cleanup

```bash
kind delete cluster --name lab-autoscale
```

## Notes

- HPA scales pods; the cluster autoscaler scales nodes. A spike needs
  both, and the slow one decides how fast you recover.
- A pod in `Pending` is not broken — it is waiting for capacity. Read
  the scheduler events before you debug anything else.
- Karpenter provisions nodes just in time and picks the cheapest
  instance that fits the pending pods. The Cluster Autoscaler scales
  pre-defined node groups and is deliberately slower and more
  conservative.
- Scale-down is where the money is saved: a node that sits idle after
  a spike is a bill. Consolidation and scale-down delays are cost
  settings, not performance settings.
- kind cannot add or remove a single node from a running cluster the
  way a cloud provider can, so the scale-out in this lab is a full
  cluster rebuild with two workers. The scheduling behaviour you
  observe is identical; only the mechanism differs.
