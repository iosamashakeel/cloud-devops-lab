# Exercise 46 — Event-driven autoscaling with KEDA

The HorizontalPodAutoscaler from exercise 21 scales on CPU and
memory. That is the wrong signal for a queue worker: a worker
blocked waiting for jobs uses almost no CPU, and a worker with
500 jobs queued looks exactly the same as one with 5 — busy.
What you actually want to scale on is the queue depth, and you
want to scale to *zero* when the queue is empty. HPA can do
neither.

KEDA (Kubernetes Event-driven Autoscaling) fills that gap. It
watches an external signal — here, the length of a Redis list —
and drives the replica count of a Deployment through a
`ScaledObject`. Under the hood KEDA still creates an HPA for
scaling between 1 and N; KEDA itself handles the 0-to-1 and
1-to-0 transitions that HPA cannot.

This exercise runs a job queue: producers push jobs onto a
Redis list, worker pods pop and process them, and KEDA keeps
roughly one worker per 5 queued jobs, down to zero workers
when there is nothing to do.

## What you will learn

- How a `ScaledObject` maps an external metric (Redis list
  length) to a replica count, including `minReplicaCount: 0`
  for scale-to-zero.
- The roles of `pollingInterval` (how often KEDA checks the
  signal) and `cooldownPeriod` (how long the queue must stay
  empty before scaling back to zero), and why both matter for
  cost and for cold-start latency.
- How KEDA and HPA divide the work: `kubectl get hpa` shows
  the HPA KEDA created and manages for you.
- Why queue-depth scaling beats CPU scaling for workers, and
  how to pick a `listLength` target from processing time and
  an acceptable wait.

## Prerequisites

- `docker`, `kind`, `kubectl`, `helm`

## Steps

### 1. Create the cluster, install KEDA, deploy queue + worker

```bash
./scripts/setup.sh
kubectl get pods -n keda
kubectl get pods,scaledobject -n keda-lab
```

Note the worker Deployment starts at **0 replicas**. With an
empty queue that is the correct, cheapest state — no pods
burning resources waiting for work that may not come.

### 2. Push some jobs and watch it scale up

```bash
./scripts/enqueue.sh 25
kubectl get pods -n keda-lab -w
```

25 jobs at a target of 5 jobs per worker should bring up
about 5 workers. Each job takes ~5 seconds to process, so the
queue drains in roughly one processing round instead of five.

While that runs, look at what KEDA built:

```bash
kubectl get hpa -n keda-lab
kubectl describe scaledobject worker -n keda-lab
```

The HPA exists, but you never wrote it — KEDA generated it
from the `ScaledObject` and feeds it the Redis metric through
its metrics adapter.

### 3. Watch it scale back to zero

Once the list is empty, wait out the `cooldownPeriod`
(30 seconds here, deliberately short for the lab; production
values are usually minutes):

```bash
kubectl exec -n keda-lab deploy/redis -- redis-cli LLEN jobs
kubectl get pods -n keda-lab -w
```

Workers disappear one by one until none are left. A plain HPA
could never take you below 1.

### 4. Check the worker logs

```bash
kubectl logs -n keda-lab -l app=worker --tail=20
```

Each line is one job picked up and finished, with the pod
name, so you can see the work spread across replicas.

### 5. Run the automated checks

```bash
./scripts/test.sh
```

This enqueues 25 jobs, asserts the worker scales above 1
replica, waits for the queue to drain, and asserts it scales
back to exactly 0.

## Tasks

1. Change `listLength` from 5 to 1 and enqueue 10 jobs. How
   many workers appear, and what does that cost you in pod
   churn versus wait time? Which target would you pick if a
   job took 60 seconds instead of 5?
2. Set `minReplicaCount: 1` and repeat step 3. What do you
   gain (no cold start on the first job) and what do you pay?
   When is that trade worth it?
3. Raise `cooldownPeriod` to 300, drain the queue, then
   enqueue a single job after 60 seconds. Why did no new pod
   need to start?
4. Kill Redis (`kubectl scale deploy/redis --replicas=0`) with
   jobs queued and read `kubectl describe scaledobject`.
   What does KEDA do when it cannot read the signal — and why
   is "keep current replicas" safer than scaling to zero?
5. Swap the trigger: replace the Redis scaler with the `cron`
   scaler so workers only run during working hours. What
   happens to jobs enqueued at night?

## Cleanup

```bash
kind delete cluster --name keda-lab
```
