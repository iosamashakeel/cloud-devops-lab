# Exercise 33 — Progressive Delivery with Argo Rollouts

Ship a new version in steps instead of all at once. [Argo
Rollouts](https://argoproj.github.io/argo-rollouts/) replaces the plain
Deployment with a `Rollout` resource that shifts traffic gradually, runs
automated checks (analysis) between steps, and rolls back automatically when
a check fails. The demo app runs in two versions so you can watch the
canary move.

## What you will learn

- Canary releases: 25% -> 50% -> 100% of traffic, with pauses between
  steps, instead of a single big-bang rollout.
- Stable vs. canary Services: Argo Rollouts keeps the stable Service on the
  old version and points the canary Service at the new pods.
- Analysis: an `AnalysisTemplate` runs a real smoke test (a Job that curls
  the canary Service) before the rollout is allowed to proceed.
- Automatic rollback: if the analysis fails, the canary is aborted and the
  old version stays live.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`
- A machine that can run kind (the scripts do not need a cloud account)

## Steps

### 1. Create the cluster and install the stack

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-rollout`, builds the demo image in
both versions (`lab-demo:33-v1` and `lab-demo:33-v2`), installs Argo
Rollouts (v1.8.2), then applies the lab manifests:

| File | What it does |
| --- | --- |
| `manifests/00-namespace.yaml` | `rollout-demo` namespace |
| `manifests/03-analysis-template.yaml` | Smoke test: curl `/health` on the canary Service |
| `manifests/02-services.yaml` | `demo-stable` and `demo-canary` Services |
| `manifests/01-rollout.yaml` | `Rollout` with canary steps 25% -> 50% -> 100% |

### 2. Check the stable version

```bash
kubectl port-forward -n rollout-demo svc/demo-stable 8080:8080
curl http://localhost:8080/   # -> version v1
```

### 3. Ship v2 as a canary

```bash
./scripts/test.sh
```

It patches the Rollout image to `lab-demo:33-v2`. Argo Rollouts then:

1. Creates one canary pod (25% weight) and runs the smoke-test analysis.
2. Pauses 20 s, shifts to 50%, pauses 20 s, then goes to 100%.
3. Once complete, the stable Service points at v2 and the old ReplicaSet
   is scaled down.

Watch it live while it runs:

```bash
kubectl get rollout demo -n rollout-demo --watch
```

### 4. See the canary Service during a release

While the rollout is in progress (before it reaches 100%), the canary
Service answers with v2 and the stable Service still answers with v1:

```bash
kubectl port-forward -n rollout-demo svc/demo-canary 8081:8080 &
curl http://localhost:8081/   # -> version v2 (canary pods only)
curl http://localhost:8080/   # -> version v1 (stable pods only)
```

## Tasks

1. **Break the canary on purpose.** Change the smoke test to hit a path
   that does not exist (`/nope` instead of `/health`), re-apply the
   AnalysisTemplate, and run `test.sh` again with a fresh image tag. What
   does `kubectl get rollout demo -n rollout-demo` show, and which version
   does the stable Service serve afterwards?
2. **Add a manual gate.** Replace the first 20 s `pause` step with a bare
   `pause: {}` (no duration). Run a release: what happens, and how do you
   continue it? (Hint: `kubectl argo rollouts promote`, or patch the
   Rollout status.)
3. **Abort mid-flight.** Start a release and, while it is paused at 25%,
   run `kubectl argo rollouts abort demo -n rollout-demo`. What happens to
   the canary pods?
4. **Compare with a Deployment.** Exercise 04 used a plain Deployment with
   a rolling update. List two failure modes a canary catches that a rolling
   update only discovers after 100% of pods are new.

## Cleanup

```bash
kind delete cluster --name lab-rollout
```

## Notes

- `test.sh` uses only plain `kubectl` (patch + status polling), so it works
  without the `kubectl-argo-rollouts` plugin. For day-to-day use the plugin
  is nicer: `kubectl argo rollouts get rollout demo -n rollout-demo` and
  `kubectl argo rollouts dashboard` give a live view of steps and analysis.
- The canary weight here is illustrative: with 4 replicas, 25% means one
  canary pod. Real traffic splitting needs an ingress or service mesh;
  Argo Rollouts supports NGINX, ALB, Istio, and others through the
  `trafficRouting` field.
- The `revisionHistoryLimit: 2` keeps only the last two ReplicaSets, so
  rollbacks stay cheap.
