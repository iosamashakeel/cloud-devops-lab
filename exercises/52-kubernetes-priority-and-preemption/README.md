# Exercise 52 — Priority and preemption: who gets evicted when the node is full

A critical pod is `Pending`, the node is full of batch work,
and nobody is coming to resize anything. Kubernetes already
has an answer for this, and it is not "wait":

- Every pod has a **priority**, an integer. Pods that name a
  **PriorityClass** get that class's value; pods that name
  none get `0`, or the value of the class marked
  `globalDefault: true` if one exists.
- When a high-priority pod cannot be scheduled, the scheduler
  looks for lower-priority pods it can **preempt**: it evicts
  them (gracefully, honouring their termination grace period)
  and schedules the important pod in the freed space. The
  evicted pods' controller simply recreates them; they stay
  `Pending` until capacity frees up.
- Priority is **not** QoS. Priority decides scheduling and
  preemption order. QoS class (Guaranteed / Burstable /
  BestEffort, from requests and limits) decides kubelet
  eviction order under memory or disk pressure on a running
  node. They answer different questions and you usually want
  both set deliberately.
- Priority also orders the scheduling queue: when capacity
  frees up, higher-priority `Pending` pods are tried first.

This exercise fills a single-node kind cluster with
low-priority "filler" pods whose CPU requests are sized from
the node's actual allocatable CPU, then submits one
high-priority pod and watches the scheduler kick a filler
pod out to make room.

## What you will learn

- How PriorityClasses map names to values, and what
  `globalDefault` does to pods that ask for nothing.
- How preemption actually unfolds: the `Preempted` event on
  the victim, the victim's graceful termination, the
  replacement pod the Deployment creates, and why the
  critical pod may sit `Pending` for a few seconds with
  `nominatedNodeName` set while the victim drains.
- Why preemption only ever evicts **strictly lower**
  priority pods, and why it will not help if the node is full
  of pods with equal or higher priority.
- `preemptionPolicy: Never`: a pod that jumps the queue
  (higher priority, scheduled first when space frees) but
  never evicts anyone. Useful for "important, but not worth
  killing running work for".
- The built-in classes `system-cluster-critical` (2000000000)
  and `system-node-critical` (2000001000), and why handing
  out huge priority values to ordinary workloads is a good
  way to preempt things you did not mean to.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`

## Steps

### 1. Fill the node with low-priority work

```bash
./scripts/setup.sh
kubectl get pods -n priority-lab -o wide
```

`setup.sh` reads the node's allocatable CPU, sizes each of
the two filler pods at 45% of it (so together they reserve
90%), and applies them with the `lab-low` PriorityClass
(value `1000`). The sizing is why the manifests contain
`__FILLER_CPU__` placeholders: a fixed request that fills a
4-core laptop would barely dent a 32-core workstation, and
preemption would never trigger. Both filler pods should be
`Running`.

Check the priorities the pods actually got:

```bash
kubectl get pods -n priority-lab \
  -o custom-columns=NAME:.metadata.name,PRIORITY:.spec.priority,CLASS:.spec.priorityClassName
```

### 2. Submit the critical pod and watch preemption

`setup.sh` already applied the critical deployment (priority
class `lab-high`, value `100000`, requesting 20% of the
node). There was not 20% free, so the scheduler preempted
one filler pod. Look at the evidence:

```bash
kubectl get pods -n priority-lab
kubectl get events -n priority-lab --sort-by=.lastTimestamp
```

You should see one filler pod `Running`, its replacement
`Pending` (the Deployment wants 2 replicas and keeps trying),
and the critical pod `Running`. In the events, look for
`Preempted` on the evicted filler pod and
`Successfully assigned` for the critical pod.

Ask the app who it is:

```bash
kubectl port-forward -n priority-lab svc/critical-app 8080:80 &
curl -s localhost:8080/
```

The response reports the pod name and its priority, read
from the downward API (`spec.priority`), so you can confirm
the running pod really carries value `100000`.

### 3. Free the space and watch the queue order

```bash
kubectl scale deployment/critical-app -n priority-lab --replicas=0
kubectl get pods -n priority-lab -w
```

With the critical pod gone, the `Pending` filler pod
schedules immediately. Nothing restarted it; it was queued
the whole time. Now scale the critical app back up and watch
the cycle repeat:

```bash
kubectl scale deployment/critical-app -n priority-lab --replicas=1
kubectl get pods -n priority-lab -w
```

### 4. Run the automated checks

```bash
./scripts/test.sh
```

The test asserts the critical pod is `Running`, at least one
filler replica is not (preempted and waiting), and a
`Preempted` event exists in the namespace. It is safe to run
repeatedly, including after step 3 if you scaled the critical
app back to 1 first.

## Tasks

1. Add `preemptionPolicy: Never` to the `lab-high` class,
   delete and recreate the critical pod, and observe: it now
   stays `Pending` instead of evicting a filler. Which real
   workloads deserve queue-jumping without eviction?
2. Raise `lab-low` to the same value as `lab-high` and repeat.
   Preemption stops, because victims must be strictly lower
   priority. What does that imply for teams who all pick
   "priority 100000" for their own services?
3. Mark a class `globalDefault: true` with a modest value
   and deploy a pod with no `priorityClassName`. Confirm its
   `spec.priority`, then think about what a global default
   does to every existing workload that never asked for one.
4. The filler pods request CPU but set no limits, so they are
   Burstable QoS. Under memory pressure on the node, which
   pods does the kubelet evict first, and how does that order
   interact with priority? (Hint: kubelet eviction ranks by
   QoS and usage relative to requests, with priority as a
   tie-breaker — it is not the scheduler's preemption.)

## Cleanup

```bash
kind delete cluster --name priority-lab
```
