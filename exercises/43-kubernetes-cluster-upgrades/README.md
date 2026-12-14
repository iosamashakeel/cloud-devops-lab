# Exercise 43 — Cluster upgrades without downtime

Upgrades are the moment a cluster either proves it was built well
or falls over in production. The safe way through one is not a
single command: it is a sequence — check the version skew, make
sure the workloads can survive a node disappearing, drain one node
at a time, upgrade it, bring it back, and only then move on to the
next. This exercise practises that sequence on a kind cluster with
two workers, and gives you a real `kubeadm` upgrade script for the
day you run it against a real cluster.

The demo app is a tiny server with three replicas and a
PodDisruptionBudget that requires at least two of them to stay up.
That one line is the difference between an upgrade that nobody
notices and an upgrade that takes the app down with the node.

## What you will learn

- The Kubernetes version skew policy: control plane first, then
  kubelets, and how far apart the versions are allowed to be.
- `kubectl cordon` vs `kubectl drain`: cordon stops new pods, drain
  also evicts the ones already there.
- `PodDisruptionBudget`: how `minAvailable` stops a drain from
  evicting the last healthy replica, and what a drain looks like
  when the budget blocks it.
- `kubeadm upgrade plan` and `kubeadm upgrade apply`: what the
  control plane upgrade actually does, step by step.
- How to upgrade a worker node: drain, upgrade kubeadm/kubelet/
  kubectl, restart kubelet, uncordon — and why the order matters.
- Why a kind cluster is upgraded differently: kind nodes are
  containers, so you recreate them instead of running kubeadm on
  them. The drain and PDB practice still transfers one to one.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`
- For `scripts/upgrade.sh`: a real kubeadm cluster and root access
  on its nodes. It refuses to run against kind and defaults to
  `--dry-run` unless you pass `--apply`.

## Steps

### 1. Create the cluster and deploy the app

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-upgrades` with one
control-plane node and two workers, builds the demo image, and
applies the lab manifests:

| File | What it does |
| --- | --- |
| `manifests/kind-config.yaml` | 1 control-plane + 2 worker nodes |
| `manifests/00-namespace.yaml` | `upgrade-lab` namespace |
| `manifests/01-deployment.yaml` | Demo app, 3 replicas, spread across nodes |
| `manifests/02-poddisruptionbudget.yaml` | At least 2 replicas must stay available |
| `manifests/03-service.yaml` | ClusterIP Service for the app |

### 2. Check where the replicas landed

```bash
kubectl get pods -n upgrade-lab -o wide
kubectl get pdb -n upgrade-lab
```

The Deployment uses `podAntiAffinity`, so the three replicas
should sit on different nodes — two workers plus the
control-plane node, since kind control-plane nodes are
schedulable by default. Note the PDB: `minAvailable: 2` out of
3 replicas. That is the budget the drain has to respect.

### 3. Run the preflight checks

```bash
./scripts/preflight.sh
```

It prints the client and server versions, every node's kubelet
version, and whether the cluster already violates the skew
policy. On a fresh kind cluster everything matches; run it
again after any upgrade step and watch the skew appear and then
close. A control plane that is more than one minor version ahead
of a kubelet is out of policy — that is the number to remember.

### 4. Drain a worker the safe way

```bash
./scripts/drain-demo.sh
```

It cordons one worker, drains it with a 60-second timeout, and
waits for the evicted pods to come back on the remaining nodes.
While the drain runs, keep an eye on the PDB:

```bash
kubectl get pdb -n upgrade-lab -w
```

The drain evicts one replica at a time, because evicting two
would drop the app below `minAvailable: 2`. If you drain the
node that holds two replicas, the second eviction waits until
the first pod is running again somewhere else. That waiting is
the PDB doing its job — it feels slow, and that slowness is the
point.

When the drain finishes, the script uncordons the node again,
so the cluster is back to full strength.

### 5. See what a blocked drain looks like

Scale the Deployment down to one replica and drain again:

```bash
kubectl scale deploy/demo -n upgrade-lab --replicas=1
kubectl drain lab-upgrades-worker --ignore-daemonsets --timeout=30s
```

The drain hangs: with one replica and `minAvailable: 2`, no
eviction is allowed at all, and the command times out. That is
exactly what happens in production when someone sets a PDB too
tightly — the node can never be drained and the upgrade stalls.
Recover with Ctrl-C, then scale back up and uncordon:

```bash
kubectl scale deploy/demo -n upgrade-lab --replicas=3
kubectl uncordon lab-upgrades-worker
```

Then fix the lesson in the manifest: a PDB for a single replica
should use `maxUnavailable: 1` instead of `minAvailable: 2`, so
the pod can move. That distinction — absolute floor vs number
allowed to go down — is worth getting right before you need it.

### 6. Upgrade a real kubeadm cluster

On a kind cluster there is no kubeadm upgrade to run — the nodes
are containers, and you upgrade kind by recreating them. For a
real cluster, `scripts/upgrade.sh` is the procedure:

```bash
./scripts/upgrade.sh --dry-run          # prints every step, changes nothing
./scripts/upgrade.sh --apply 1.31.2     # control plane, then workers, one at a time
```

It refuses to run unless it can see a kubeadm-built cluster, and
it upgrades the control plane first (`kubeadm upgrade plan`,
then `kubeadm upgrade apply`), then each worker in turn: drain,
upgrade the packages, restart kubelet, uncordon. Read it before
you run it — the comments say what each step is for and what can
go wrong.

### 7. Run the checks

```bash
./scripts/test.sh
```

It verifies the cluster is reachable, all three replicas are
available, the PDB is in place with `minAvailable: 2`, the
replicas are spread across nodes, and a drain of a worker with
the PDB in place completes without dropping the app below two
available replicas.

## Tasks

1. **Break the skew on purpose.** kind lets you create a cluster
   with an older node image: create a second cluster with an old
   image and run `preflight.sh` against it. Which versions does
   it report, and which rule of the skew policy is broken?
2. **A tighter budget.** Change the PDB to `maxUnavailable: 1`
   and repeat step 5. Does the single-replica drain still block?
   Which form — `minAvailable` or `maxUnavailable` — would you
   pick for a Deployment with 2 replicas, and why?
3. **Rolling the app instead of the node.** Add a second container
   image version to the Deployment and run a rolling update with
   `kubectl rollout restart`. How does `maxSurge` / `maxUnavailable`
   interact with the PDB during the rollout?
4. **Write the runbook.** Turn `scripts/upgrade.sh` into a
   one-page runbook for your team: the checks before, the order
   of nodes, the rollback step for a worker that fails to come
   back, and who gets paged if the control plane upgrade fails
   halfway. What is the one command you run first in an incident
   during an upgrade?
5. **DaemonSets and drains.** Add a DaemonSet to the lab and drain
   a worker without `--ignore-daemonsets`. What happens, and why
   does the flag exist? Which DaemonSets in a real cluster must
   never be evicted during a drain?

## Cleanup

```bash
kind delete cluster --name lab-upgrades
```

## Notes

- Upgrade order is not a suggestion: control plane first, then
  kubelets, and never skip a minor version. 1.29 to 1.31 has to
  go through 1.30, even if `kubeadm upgrade plan` makes it look
  easy. The supported skew is one minor version between kubelet
  and control plane, and three between kubectl and the API server.
- `kubectl drain` deletes pods; it does not move them. A pod with
  no controller — a bare pod, not owned by a Deployment — is gone
  for good unless you pass `--force`. That is why everything in
  production should be owned by a controller.
- A PDB protects against *voluntary* disruptions (drains, node
  upgrades). It does nothing for involuntary ones: a node that
  crashes takes its pods with it regardless of the budget. Do not
  mistake a PDB for high availability on its own.
- Always back up etcd before a control plane upgrade
  (`etcdctl snapshot save`). The upgrade script checks for a
  recent snapshot and refuses to continue without one — that check
  is there because "the upgrade failed halfway" is the moment you
  most need a backup.
- kind clusters pin their Kubernetes version in the node image.
  `kind create cluster --image kindest/node:v1.29.0` gives you a
  1.29 cluster; upgrading it means creating a new cluster on a
  newer image and moving the workloads. Practise the drain and
  PDB parts here, and run the kubeadm script on a real cluster.
