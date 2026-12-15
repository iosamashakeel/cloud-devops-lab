# Exercise 44 — Scheduling: taints, tolerations and affinity

By default the scheduler puts a pod on any node with room for it.
That stops being good enough the moment nodes stop being
interchangeable: one pool has GPUs, one is reserved for batch
jobs, one zone must hold a replica of everything. Kubernetes
gives you three tools for this, and they point in different
directions:

- **Taints and tolerations** let a *node* repel pods. A tainted
  node accepts only pods that explicitly tolerate the taint.
- **Node affinity** lets a *pod* ask for nodes with certain
  labels, either as a hard requirement or as a preference.
- **Topology spread constraints** let a *workload* ask for its
  replicas to be spread evenly across nodes or zones.

The mistake everyone makes once: a toleration alone does not
attract a pod to a node, it only permits it. To pin a workload
to a dedicated pool you need both halves — a taint so nothing
else lands there, and affinity so your pods actually choose it.
This exercise builds exactly that on a kind cluster with two
workers: one general pool, one tainted batch pool.

## What you will learn

- The three taint effects: `NoSchedule` (no new pods),
  `PreferNoSchedule` (avoid if possible) and `NoExecute`
  (evict running pods that do not tolerate it).
- Why a toleration is permission, not attraction, and why a
  dedicated node pool needs a taint *and* node affinity.
- Required vs preferred node affinity
  (`requiredDuringSchedulingIgnoredDuringExecution` vs
  `preferredDuringSchedulingIgnoredDuringExecution`), and what
  the `IgnoredDuringExecution` part means for running pods.
- Topology spread constraints: `maxSkew`, `topologyKey`, and
  `DoNotSchedule` vs `ScheduleAnyway`.
- How to read a `Pending` pod: `kubectl describe pod` events
  name the exact taint or affinity rule that filtered every
  node out.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`

## Steps

### 1. Create the cluster and set up the two pools

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-scheduling` with one
control-plane node and two workers, then turns the workers into
two pools:

| Node | Label | Taint |
| --- | --- | --- |
| `lab-scheduling-worker` | `lab-pool=general` | none |
| `lab-scheduling-worker2` | `lab-pool=batch` | `dedicated=batch:NoSchedule` |

It then builds the demo image and applies the lab manifests:

| File | What it does |
| --- | --- |
| `manifests/kind-config.yaml` | 1 control-plane + 2 worker nodes |
| `manifests/00-namespace.yaml` | `scheduling-lab` namespace |
| `manifests/01-deployment-web.yaml` | 2 replicas, spread across nodes |
| `manifests/02-deployment-batch.yaml` | Pinned to the batch pool |
| `manifests/03-deployment-cache.yaml` | Prefers the general pool |
| `manifests/04-service.yaml` | ClusterIP Service for the web app |

### 2. See where everything landed

```bash
kubectl get pods -n scheduling-lab -o wide
kubectl describe node lab-scheduling-worker2 | grep -A2 Taints
```

The two `batch` replicas sit on `lab-scheduling-worker2`: their
required node affinity asks for `lab-pool=batch`, and their
toleration lets them past the `dedicated=batch:NoSchedule`
taint. The `web` and `cache` pods are anywhere *except*
worker2 — they have no toleration, so the taint repels them
even though the node has plenty of free capacity.

### 3. Watch a pod fail to schedule

```bash
./scripts/taint-demo.sh
```

It creates a pod that asks for the batch pool by affinity but
forgets the toleration. The pod stays `Pending`, and the events
say why, in so many words: the node had the taint
`dedicated=batch` and the pod did not tolerate it. That event
message is the first thing to read whenever a pod will not
schedule in a real cluster — it names the rule, not just the
symptom. The script deletes the pod again at the end.

### 4. Remove one half of the pin and watch it break

Delete the toleration from `02-deployment-batch.yaml` and apply
it: new batch pods go `Pending`, because affinity demands the
batch node and the taint refuses them. Now instead keep the
toleration and delete the affinity: the pods *may* land on the
batch node, but nothing makes them choose it, so they spread
over every node like ordinary pods. That is the whole lesson in
one experiment — toleration permits, affinity attracts, and a
dedicated pool needs both.

Restore the manifest when you are done:

```bash
kubectl apply -f manifests/02-deployment-batch.yaml
```

### 5. Preferred affinity and topology spread

The `cache` Deployment uses *preferred* affinity for
`lab-pool=general` with weight 80. It should land on the
general worker, but if that node were full or cordoned, the pod
would still schedule elsewhere instead of going `Pending` —
preference, not requirement. Compare that with the `batch`
Deployment, where the same rule is required and a missing
batch node means `Pending` forever.

The `web` Deployment instead asks for spread: a topology
spread constraint with `maxSkew: 1` on
`kubernetes.io/hostname` and `whenUnsatisfiable: DoNotSchedule`.
With two replicas, one node may hold at most one more replica
than another, so the pair splits across two nodes. Scale it to
four and watch the distribution stay even; then change
`DoNotSchedule` to `ScheduleAnyway` and think about which one
you want when a node dies at 3 a.m. — strict spread can leave
replicas `Pending` exactly when you most need them running.

### 6. Run the checks

```bash
./scripts/test.sh
```

It verifies the cluster is reachable, all three Deployments are
available, the batch replicas are on the tainted node, no web
or cache pod landed there, the taint and pool labels are in
place, and the web replicas are spread over more than one node.

## Tasks

1. **NoExecute.** Change the batch taint to
   `dedicated=batch:NoExecute` and remove the toleration from a
   running workload that sits on worker2. How fast is it
   evicted, and what does `tolerationSeconds` change? Which
   effect would you use to drain a node pool for maintenance?
2. **A GPU pool.** Design the labels, taint and affinity for a
   pool of GPU nodes that only ML jobs may use, where ML jobs
   must never run on CPU-only nodes. Which parts are required,
   which preferred, and why?
3. **Zone spread.** Rewrite the web topology constraint to
   spread across `topology.kubernetes.io/zone` instead of
   hostname. On this cluster every node is in the same (empty)
   zone — what happens to the second replica, and what does
   that tell you about testing zone rules on kind?
4. **IgnoredDuringExecution.** Relabel the batch node to
   `lab-pool=general` while batch pods are running on it. Do
   they move? Restart one pod — where does the replacement go,
   and why? When would you want the opposite behaviour?
5. **DaemonSets and taints.** Why do node agents like log
   collectors and CNI plugins carry tolerations for almost
   every taint? What breaks if your monitoring DaemonSet lacks
   a toleration for the batch pool?

## Cleanup

```bash
kind delete cluster --name lab-scheduling
```

## Notes

- A taint without matching affinity only *reserves* a node; it
  does not fill it. A toleration without affinity only
  *permits*; it does not pin. Dedicated pools need the pair.
- `NoSchedule` does not evict pods that are already running —
  it only stops new ones. To empty a node you want `NoExecute`
  or a drain (exercise 43). The control-plane taint
  `node-role.kubernetes.io/control-plane:NoSchedule` on real
  kubeadm clusters is the same mechanism; kind leaves its
  control-plane node schedulable, which is why web pods may
  land there in this lab.
- Required affinity is a hard filter: if no node matches, the
  pod stays `Pending` and the events say so. Preferred
  affinity is a scoring bonus among the nodes that passed the
  filters. Reach for preferred unless running on the wrong
  node is worse than not running at all.
- `IgnoredDuringExecution` means the rule is checked when the
  pod is scheduled, not continuously. Relabelling a node does
  not move running pods; the new label only affects pods
  scheduled afterwards.
- Topology spread counts only nodes that pass the pod's other
  filters. The tainted batch node does not count for the web
  Deployment, so its two replicas spread over the remaining
  nodes — constraints compose, they do not override each other.
