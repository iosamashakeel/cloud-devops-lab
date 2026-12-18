# Exercise 47 — Native sidecar containers

Sidecars (a log shipper, a proxy, a config reloader running
next to your app in the same pod) used to be a hack: you added
a second regular container and lived with three lifecycle
problems.

1. **Startup race.** The app could start and write logs before
   the shipper was watching. Early lines were lost.
2. **Jobs never finish.** A Job's pod only succeeds when every
   container exits. A shipper runs forever, so batch jobs with
   a sidecar hung until someone killed them.
3. **Shutdown race.** On pod deletion every container got
   SIGTERM at once. The shipper could die before the app wrote
   its last lines, or the app could keep logging into a file
   nobody was shipping any more.

Native sidecars (stable since Kubernetes 1.29) fix all three.
A native sidecar is an **init container with
`restartPolicy: Always`**. That one field changes its whole
lifecycle: it starts before the main containers, keeps running
for the pod's life, restarts if it crashes, and is terminated
only after the main containers have exited.

This exercise runs a web app that writes an access log to a
shared `emptyDir`, a shipper sidecar that tails it, and a batch
Job with the same sidecar to prove the Job now completes.

## What you will learn

- How to declare a native sidecar (`initContainers` +
  `restartPolicy: Always`) and how its lifecycle differs from
  both plain init containers and old-style sidecars.
- How a `startupProbe` on the sidecar holds the main container
  back until the sidecar is ready, removing the startup race.
- Why Jobs with native sidecars complete, and the termination
  order (main containers first, sidecars last, in reverse
  order of definition) that lets a shipper drain final lines.
- Where sidecar resources count: for scheduling, the pod's
  effective request is the higher of the main containers' sum
  and each init/sidecar stage, so a fat sidecar can decide
  which node the pod fits on.

## Prerequisites

- `docker`, `kind`, `kubectl` (cluster on Kubernetes 1.29+;
  current kind images qualify)

## Steps

### 1. Create the cluster and deploy

```bash
./scripts/setup.sh
kubectl get pods -n sidecar-lab
kubectl describe pod -n sidecar-lab -l app=web | grep -A3 "Init Containers"
```

Note where `log-shipper` shows up: under init containers, but
with state `Running`, not `Terminated` like the plain
`prepare-log-dir` init container next to it. Same list,
completely different lifecycle, decided by one field.

### 2. Generate traffic and watch the shipper

```bash
kubectl exec -n sidecar-lab deploy/web -c web -- python3 -c \
  "import urllib.request; print(urllib.request.urlopen('http://localhost:8080/').read().decode())"
kubectl logs -n sidecar-lab deploy/web -c log-shipper
```

Every request line the app wrote to the shared file appears in
the shipper's log as `shipped: ...`, including the very first
`app started` line. That first line is the startup race being
gone: the sidecar's `startupProbe` kept the app from starting
until the shipper was tailing.

### 3. Run the batch Job

```bash
kubectl apply -f manifests/02-job.yaml
kubectl wait --for=condition=Complete -n sidecar-lab job/batch-report --timeout=120s
kubectl get pods -n sidecar-lab -l app=batch-report
POD=$(kubectl get pods -n sidecar-lab -l app=batch-report -o jsonpath='{.items[0].metadata.name}')
kubectl logs -n sidecar-lab "$POD" -c log-shipper
```

The Job completes in about ten seconds. The shipper's log ends
with the `batch finished` line and `shipper drained and
exiting`: the main container exited first, then Kubernetes
sent the sidecar SIGTERM, and the shipper flushed what was
left before dying. With an old-style sidecar this Job would
still be `Running` tomorrow.

### 4. Break the sidecar and watch it restart

```bash
kubectl exec -n sidecar-lab deploy/web -c log-shipper -- python3 -c "import os, signal; os.kill(1, signal.SIGKILL)"
kubectl get pods -n sidecar-lab -w
```

The pod does not restart and the app keeps serving; only the
sidecar container restarts (`RESTARTS` climbs by one). A plain
init container that crashes after startup would never come
back, because it already finished its job.

### 5. Run the automated checks

```bash
./scripts/test.sh
```

This asserts the sidecar's shape (`restartPolicy: Always` on
an init container), that a request reaches the shipper log,
and that the Job completes with its final line shipped.

## Tasks

1. Convert the shipper to an old-style sidecar: move it from
   `initContainers` to `containers` in `02-job.yaml` (drop
   `restartPolicy`), apply, and watch the Job. How long before
   you give up and delete it? Which container is keeping the
   pod alive?
2. Remove the `startupProbe` from the Deployment's sidecar and
   roll the pod a few times (`kubectl rollout restart`). Does
   `app started` still always reach the shipper? What does the
   shipper's read-from-offset-0 hide here, and when would a
   real shipper (starting at end-of-file) lose lines?
3. Add a second native sidecar after `log-shipper` (for
   example a metrics exporter printing a line every 5
   seconds), delete the pod, and read both sidecars' final
   logs. In which order were they terminated, and why is
   reverse-definition order the useful default?
4. Give the shipper a memory request of `2Gi` and re-apply.
   Where does the pod land, and what does
   `kubectl describe pod` say about its effective requests?
   When would a sidecar's request, not the app's, decide
   scheduling in production?
5. The shipper mounts the log volume `readOnly: true`. What
   breaks if the app instead logs to stdout and the shipper
   is removed entirely (the usual Kubernetes advice)? When is
   a file plus sidecar still the right answer?

## Cleanup

```bash
kind delete cluster --name sidecar-lab
```
