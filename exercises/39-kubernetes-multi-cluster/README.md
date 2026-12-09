# Exercise 39 — Kubernetes multi-cluster: the same app in two places

One cluster is a single point of failure. A bad upgrade, a cloud
region outage, or a misapplied manifest can take your whole app down
even when every pod inside the cluster is healthy. The answer is
running the same workload in more than one cluster and being able to
move traffic between them.

This exercise runs the same demo app on two kind clusters at once —
`lab-eu` and `lab-us` — and teaches the day-to-day mechanics of
working with several clusters: switching contexts, deploying the same
manifests to both, telling the clusters apart, and proving that one
cluster going down does not take the app down.

The manifests here are deliberately plain: no federation control
plane, no service mesh spanning clusters. That is the point. Before
you reach for Karmada, Liqo, or a multi-cluster mesh, you need to be
comfortable with the basics — two clusters, two contexts, one app —
because every fancier tool is built on top of exactly this.

## What you will learn

- How `kubectl` contexts work and how to switch between clusters
  without mixing them up (`kubectl config use-context`, `--context`).
- How to deploy identical manifests to two clusters and keep them
  in sync — and what drifts when you only update one.
- How to tell clusters apart at runtime: the app reports which
  cluster served each request via the `CLUSTER_NAME` variable.
- A simple failover test: stop the app in one cluster and confirm
  the other still answers, then bring the first one back.
- When multi-cluster is worth it (regional outages, data residency,
  blast-radius limits) and when a single well-run cluster is enough.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`
- A machine that can run two kind clusters at once (about 2 GB RAM
  free); the scripts need no cloud account

## Steps

### 1. Create both clusters and deploy the app to each

```bash
./scripts/setup.sh
```

This creates two kind clusters, `lab-eu` and `lab-us`, builds the
demo image once and loads it into both, then deploys the same
manifests to each:

| File | What it does |
| --- | --- |
| `manifests/00-namespace.yaml` | `multi-demo` namespace in both clusters |
| `manifests/01-deployment.yaml` | Demo app, 2 replicas, `CLUSTER_NAME` set per cluster |
| `manifests/02-service.yaml` | NodePort service so you can reach the app from your machine |
| `manifests/kind-config-eu.yaml` | kind config for `lab-eu`, app on host port 8080 |
| `manifests/kind-config-us.yaml` | kind config for `lab-us`, app on host port 8081 |

The app in `lab-eu` answers on http://localhost:8080 and the app in
`lab-us` on http://localhost:8081.

### 2. Prove both clusters serve traffic

```bash
./scripts/test.sh
```

This curls both ports, checks each `/healthz`, and verifies the two
clusters report different names — if both answers say the same
cluster, something is misconfigured.

### 3. Fail over: take one cluster down

```bash
./scripts/failover.sh
```

This scales the deployment in `lab-eu` to zero, shows that
`lab-us` keeps answering, then scales `lab-eu` back up and confirms
both are healthy again. In a real setup a load balancer or DNS would
move the traffic; here you see the part that matters first — the
second cluster is actually there and serving.

## Tasks

1. Run `kubectl config get-contexts` and note both contexts. Switch
   to `kind-lab-us` and run `kubectl get pods -n multi-demo` — then
   switch back. Get used to checking which context you are on
   *before* every destructive command.
2. Change the app version in one cluster only
   (`kubectl --context kind-lab-eu set env deployment/demo
   APP_VERSION=39-eu-v2`) and run `./scripts/test.sh`. Observe the
   drift: the two clusters now serve different versions. Fix it by
   applying the same change to `lab-us`.
3. Add a third cluster (`lab-ap`) by copying
   `manifests/kind-config-eu.yaml`, changing the name and host port,
   and extending `setup.sh`. Three clusters is where the copy-paste
   approach starts to hurt — that pain is exactly what GitOps
   (exercise 15) and Kustomize overlays (exercise 34) exist to fix.
4. Delete the `lab-us` cluster entirely (`kind delete cluster
   --name lab-us`) and re-run `./scripts/setup.sh`. Time how long a
   full rebuild takes: that is your recovery time if a cluster is
   lost for real.

## Cleanup

```bash
kind delete cluster --name lab-eu
kind delete cluster --name lab-us
```

## Going further

- Exercise 15 (GitOps with Argo CD) shows how to keep several
  clusters in sync from one Git repo instead of applying manifests
  by hand twice.
- Exercise 34 (GitOps with Kustomize overlays) shows per-cluster
  differences — like `CLUSTER_NAME` — done properly with overlays
  instead of `kubectl set env`.
- Real multi-cluster tools to explore next: Karmada (federated
  scheduling), Liqo (cluster peering), and Submariner (cross-cluster
  networking).
