# Exercise 37 — Chaos engineering with Chaos Mesh

Everything in this lab so far assumed the cluster behaves. Real clusters
do not: nodes die, pods get OOMKilled, the network stalls for 300 ms
for no reason anyone can explain afterwards. Chaos engineering is the
practice of causing those failures on purpose, in a controlled way, so
you find out *before* production whether your app actually survives
them. This exercise installs Chaos Mesh on a kind cluster and runs
three classic experiments against a demo app: killing a pod, adding
network delay, and stressing a container's CPU.

The demo app keeps a small counter in memory, so a pod kill is visible:
the counter resets when the pod is replaced. A PodDisruptionBudget
guards the Deployment, so you can watch the experiment respect it —
Chaos Mesh will not take the service below the budget.

## What you will learn

- How Chaos Mesh is installed and what its pieces do (controller,
  daemon, dashboard).
- `PodChaos` with `pod-kill`: what happens to a Deployment, its
  endpoints, and in-memory state when a pod disappears.
- `NetworkChaos` with `delay`: how latency shows up in a client, and
  why timeouts and retries matter more than raw speed.
- `StressChaos`: what CPU pressure does to a pod that has no limits,
  and to one that has.
- `PodDisruptionBudget`: the guardrail that keeps an experiment from
  taking a whole service down, and how to prove it held.
- The workflow that keeps chaos safe: blast radius first (one pod,
  one namespace, a time limit), experiment second, verify third.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`
- `helm` (Chaos Mesh is installed from its Helm chart)
- A machine that can run kind (the scripts do not need a cloud account)

## Steps

### 1. Create the cluster, install Chaos Mesh, deploy the demo

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-chaos`, builds the demo image,
installs Chaos Mesh (controller + daemon + dashboard) with Helm, and
applies the lab manifests:

| File | What it does |
| --- | --- |
| `manifests/00-namespace.yaml` | `chaos-demo` namespace |
| `manifests/01-deployment.yaml` | Demo app, 3 replicas, probes, sane requests |
| `manifests/02-service.yaml` | ClusterIP Service in front of the pods |
| `manifests/03-poddisruptionbudget.yaml` | `minAvailable: 2` — at most one pod down at a time |
| `manifests/04-podchaos-kill.yaml` | PodChaos: kill one pod, 30 seconds |
| `manifests/05-networkchaos-delay.yaml` | NetworkChaos: +300 ms latency, 60 seconds |
| `manifests/06-stresschaos.yaml` | StressChaos: 80% CPU load on one pod, 60 seconds |

The experiment manifests (04–06) are not applied by `setup.sh` — you
apply them yourself in steps 3–5, so nothing runs against the app
until you choose it.

### 2. Check the app answers and holds state

```bash
kubectl port-forward svc/demo -n chaos-demo 8080:8080
curl http://localhost:8080/healthz
curl http://localhost:8080/state
curl http://localhost:8080/state
```

`/state` returns the pod name and a counter that increments on every
call. Note which pod answers and what the counter reads — you will
compare after the kill.

### 3. Kill a pod

```bash
kubectl apply -f manifests/04-podchaos-kill.yaml
kubectl get pods -n chaos-demo -w
```

Watch one pod go `Terminating` and a fresh one come up. The
Deployment keeps 3 replicas and the Service keeps answering — the only
visible damage is the `/state` counter resetting on the replaced pod:

```bash
curl http://localhost:8080/state
```

Then check the experiment recorded what it did:

```bash
kubectl get podchaos -n chaos-demo
kubectl describe podchaos kill-one-pod -n chaos-demo
```

The experiment deletes itself after its 30 second duration, but remove
it explicitly to be sure:

```bash
kubectl delete -f manifests/04-podchaos-kill.yaml
```

### 4. Add 300 ms of network delay

```bash
kubectl apply -f manifests/05-networkchaos-delay.yaml
time curl -s http://localhost:8080/healthz
```

Every request now takes at least 300 ms. That is what a bad network
day feels like — and it is why clients need timeouts. Watch the delay
land and lift:

```bash
kubectl get networkchaos -n chaos-demo
kubectl delete -f manifests/05-networkchaos-delay.yaml
time curl -s http://localhost:8080/healthz
```

### 5. Stress one pod's CPU

```bash
kubectl apply -f manifests/06-stresschaos.yaml
kubectl top pods -n chaos-demo
```

One pod sits near its CPU limit while the other two stay quiet. Hit
`/work?cpu_seconds=2` on the Service a few times: the stressed pod
answers slowly, the others do not. Then remove the experiment and
watch the numbers settle.

### 6. Prove the budget held

During the pod kill, at most one pod was unavailable — that is the
PodDisruptionBudget doing its job. Check it:

```bash
kubectl get pdb -n chaos-demo
kubectl describe pdb demo-pdb -n chaos-demo
```

`ALLOWED DISRUPTIONS` should read 1. Try to break the budget on
purpose: scale the Deployment to 2 replicas and re-apply the kill
experiment. Chaos Mesh still kills one pod, but the budget now allows
only 0 disruptions — watch what the experiment does, and what the
Deployment does, then scale back to 3.

### 7. Look at the dashboard

```bash
kubectl port-forward svc/chaos-dashboard -n chaos-mesh 2333:2333
```

Open <http://localhost:2333> and look at the experiment history. Every
experiment you ran is listed with its status and timeline — that audit
trail is half the point of running chaos through a tool instead of
`kubectl delete pod` by hand.

### 8. Run the checks

```bash
./scripts/test.sh
```

It verifies Chaos Mesh is running, the demo is available, a pod-kill
experiment actually kills and replaces a pod while the Deployment
stays available, the PDB allows exactly one disruption, and the
network-delay experiment measurably slows responses while it is
active.

## Tasks

1. **Kill the whole Deployment.** Change the PodChaos `mode` from
   `one` to `all` and the PDB `minAvailable` from 2 to 1. What happens
   to the Service while all three pods restart? What does the counter
   show afterwards, and what would a real app need to survive that
   (hint: the counter lives in memory — where should it live instead)?
2. **Find the latency budget.** Raise the NetworkChaos delay to 2
   seconds and call `/slow?delay_ms=500` (the app's own artificial
   delay) at the same time. At what point does a client give up, and
   where would you set the timeout for a Service that calls this one?
3. **Stress vs. limits.** The demo has a CPU limit of 500 m. Run the
   StressChaos experiment with `load: 100` and two workers, then
   remove the CPU limit from the Deployment and run it again. What
   changes in `kubectl top`, and why does the limit protect the other
   pods on the same node?
4. **Write a game day.** Draft a one-page runbook for a 30-minute
   chaos session on a staging cluster: the hypothesis, the blast
   radius, the abort conditions, who watches what, and what "pass"
   means. Use the three experiments in this lab as the starting set.
5. **Chaos without the tool.** Reproduce the pod-kill experiment by
   hand with `kubectl delete pod` and a stopwatch. What do you lose
   compared with Chaos Mesh — scheduling, audit trail, automatic
   cleanup — and when is the manual version actually enough?

## Cleanup

```bash
kind delete cluster --name lab-chaos
```

## Notes

- Chaos Mesh on kind needs the containerd socket
  (`/run/containerd/containerd.sock`); the Helm values in this lab
  set it. On a managed cluster the runtime and socket path differ —
  check the daemon's logs first if experiments do nothing.
- Every experiment in this lab has a `duration` and a narrow selector
  (one namespace, one app label). Never run an experiment without
  both: an unbounded experiment in the wrong namespace is how a game
  day becomes an incident.
- PodChaos `pod-kill` deletes the pod; the Deployment recreates it.
  That is the point — you are testing the controller and the Service,
  not the pod. If a pod does not come back, the experiment found a
  real bug.
- NetworkChaos delay applies to traffic *to* the selected pods by
  default (`direction: to`). Delay in the other direction needs a
  second rule — asymmetric latency is a different failure mode.
- The dashboard is unauthenticated in this lab. On any shared cluster,
  put it behind authentication; it can kill pods, so it is not a toy.
