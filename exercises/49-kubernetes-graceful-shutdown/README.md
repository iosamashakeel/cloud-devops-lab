# Exercise 49 — Graceful shutdown and PodDisruptionBudgets

Deleting a pod is easy. Deleting it without dropping requests
is the work. When Kubernetes terminates a pod, several things
happen at once, and they do not happen in a tidy order:

1. The pod is marked `Terminating` and removed from Service
   endpoints — but kube-proxy, ingress controllers and clients
   with cached connections learn about that over the next few
   seconds, not instantly.
2. The `preStop` hook runs, if there is one. The app is still
   serving during it.
3. The kubelet sends `SIGTERM` to PID 1 in the container.
4. After `terminationGracePeriodSeconds` (30s by default) the
   kubelet sends `SIGKILL` and whatever was in flight is gone.

A graceful app uses that window: fail readiness so no new
traffic arrives, keep liveness green so it is not restarted
mid-drain, finish in-flight requests, then exit. A
PodDisruptionBudget (PDB) covers the other half of the
problem: it limits how many pods a *voluntary* disruption —
node drain, cluster upgrade, autoscaler scale-down — may take
down at once, so maintenance cannot evict your whole service.

## What you will learn

- The exact termination sequence, and where the race between
  endpoint removal and SIGTERM drops requests.
- Why readiness and liveness must be different endpoints:
  readiness says "send me traffic", liveness says "restart
  me". During a drain you want the first off and the second
  on.
- How `preStop` sleep, app drain time and
  `terminationGracePeriodSeconds` have to add up, and what
  happens when they do not.
- How a PDB interacts with `kubectl drain`: what it blocks,
  what it does not cover (pod deletion, node failure,
  rollouts), and how to size `minAvailable`.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`

## Steps

### 1. Start the cluster and app

```bash
./scripts/setup.sh
kubectl get pods -n graceful-lab -o wide
kubectl get pdb -n graceful-lab
```

Three replicas spread over two workers. The PDB shows
`ALLOWED DISRUPTIONS 1`: with `minAvailable: 2` of 3, one pod
may be voluntarily evicted at a time.

### 2. Watch one pod terminate

```bash
pod=$(kubectl get pod -n graceful-lab -l app=web \
  -o jsonpath='{.items[0].metadata.name}')
kubectl logs -n graceful-lab "$pod" -f &
kubectl delete pod -n graceful-lab "$pod"
```

In the log you should see `SIGTERM received, draining for
5.0s` — but only about 5 seconds after the delete, because
the `preStop` hook sleeps first while the pod is already out
of the endpoints. Total termination takes roughly 10 seconds
(5s preStop + 5s drain), comfortably inside the 30s grace
period, and the replacement pod is ready before capacity
dips. Note the Deployment uses `maxUnavailable: 0`, so the
same holds during rollouts.

### 3. Drain a worker node

```bash
node=$(kubectl get pod -n graceful-lab -l app=web \
  -o jsonpath='{.items[0].spec.nodeName}')
kubectl drain "$node" --ignore-daemonsets --delete-emptydir-data
kubectl get pods -n graceful-lab -o wide
kubectl uncordon "$node"
```

The drain evicts the web pods on that node one at a time,
waiting for replacements to become ready on the other worker
before evicting the next, because the PDB only allows one
voluntary disruption at a time. On a real cluster this is
exactly what a node upgrade or an autoscaler scale-down does;
the PDB is what stops it from taking all three replicas down
together.

### 4. Break it on purpose: an impossible PDB

```bash
kubectl patch pdb web -n graceful-lab \
  -p '{"spec":{"minAvailable":3}}'
node=$(kubectl get pod -n graceful-lab -l app=web \
  -o jsonpath='{.items[0].spec.nodeName}')
kubectl drain "$node" --ignore-daemonsets --delete-emptydir-data
```

The drain now hangs, retrying the eviction and getting
refused: evicting any pod would leave 2 available, below the
`minAvailable: 3` floor. This is the classic stuck node
upgrade. Interrupt with Ctrl-C, then restore and uncordon:

```bash
kubectl patch pdb web -n graceful-lab \
  -p '{"spec":{"minAvailable":2}}'
kubectl uncordon "$node"
```

Rule of thumb: `minAvailable` must leave at least one pod
evictable (`replicas - 1` at most), or voluntary maintenance
can never proceed.

### 5. Run the automated checks

```bash
./scripts/test.sh
```

This asserts 3/3 replicas ready, the PDB values, the grace
period, and that the app answers. It deliberately does not
drain anything.

## Tasks

1. Set `DRAIN_SECONDS` to `40` in the Deployment and delete a
   pod. The app wants 40s but the grace period is 30s, so the
   kubelet SIGKILLs it mid-drain — check the exit code with
   `kubectl get pod -n graceful-lab <pod> -o yaml` on a
   terminating pod, or time the deletion. What should the
   grace period be for a 40s drain plus the 5s preStop?
2. Remove the `preStop` hook and hammer the Service through a
   port-forward while deleting pods in a loop
   (`kubectl port-forward -n graceful-lab svc/web 8080:80`,
   then `while true; do curl -s localhost:8080; sleep 0.2;
   done`). Do you see failed requests? That gap is the
   endpoint-propagation race the hook covers.
3. Change the PDB to `maxUnavailable: 1` instead of
   `minAvailable: 2`. Same behaviour at 3 replicas — but what
   changes when you scale to 6? Which form do you want for a
   service that autoscales?
4. Point the liveness probe at `/readyz` and delete a pod.
   During the drain readiness fails, so liveness now fails
   too and the kubelet tries to restart a pod that is already
   terminating. Explain why the two probes must not share an
   endpoint.

## Cleanup

```bash
kind delete cluster --name graceful-lab
```
