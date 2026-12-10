# Exercise 40 — Multi-tenancy: one cluster, two teams

A shared cluster is only a good idea if one team cannot eat the
other team's CPU, read the other team's traffic, or delete the other
team's pods. This exercise sets up two tenants — `team-a` and
`team-b` — on one kind cluster and gives each of them the four
guardrails that make sharing safe: a namespace of their own, a
ResourceQuota that caps what they can consume, a LimitRange that
stops a single pod from taking it all, a NetworkPolicy that keeps
their traffic apart, and RBAC that lets each team manage only its
own namespace.

The demo app is the same tiny server for both teams, so the only
difference between the tenants is the policy around them. That is
the point: multi-tenancy is not about the app, it is about the
boundaries.

## What you will learn

- `ResourceQuota`: hard caps on CPU, memory, pod count and services
  per namespace, and what happens when a Deployment would exceed
  them.
- `LimitRange`: default requests and limits, and a max per container,
  so one careless pod cannot starve its neighbours.
- `NetworkPolicy`: default-deny plus explicit allow rules, and how to
  prove two namespaces cannot talk to each other.
- `Role` and `RoleBinding`: namespace-scoped permissions for a team
  member, and how to test them with `kubectl auth can-i`.
- `PriorityClass`: giving one tenant's pods priority when the cluster
  is under pressure, and what preemption actually does.
- The order that matters: quotas and policies go in *before* the
  workloads, or the first deploy already breaks the rules.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`
- A machine that can run kind (the scripts do not need a cloud account)

## Steps

### 1. Create the cluster and both tenants

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-multitenant`, builds the demo
image, and applies the lab manifests:

| File | What it does |
| --- | --- | --- |
| `manifests/00-namespaces.yaml` | `team-a` and `team-b` namespaces |
| `manifests/01-resourcequota-team-a.yaml` | Team A: 4 CPU, 8 Gi memory, 10 pods |
| `manifests/02-resourcequota-team-b.yaml` | Team B: 2 CPU, 4 Gi memory, 5 pods |
| `manifests/03-limitrange.yaml` | Defaults and per-container max, both namespaces |
| `manifests/04-networkpolicy-deny-all.yaml` | Default deny on all ingress and egress, both namespaces |
| `manifests/05-networkpolicy-allow-dns.yaml` | Allow DNS egress so pods can resolve names |
| `manifests/06-rbac-team-a.yaml` | Role + RoleBinding for `alice` in `team-a` only |
| `manifests/07-priorityclass.yaml` | `high-priority` class for team-a workloads |
| `manifests/08-deployment-team-a.yaml` | Demo app, 2 replicas, team-a, high priority |
| `manifests/09-deployment-team-b.yaml` | Demo app, 2 replicas, team-b |
| `manifests/10-service-team-a.yaml` | ClusterIP Service for team-a's app |

### 2. Check both tenants are up

```bash
kubectl get pods -n team-a
kubectl get pods -n team-b
kubectl get quota -n team-a
kubectl get quota -n team-b
```

The quota output shows how much of each cap is used. Two replicas
with small requests barely move the numbers — that is the headroom
you will spend in step 4.

### 3. Prove the network boundary holds

Team A's pods should not reach team B's Service, and vice versa:

```bash
kubectl exec -n team-a deploy/demo-a -- \
  curl -s -m 3 http://demo-b.team-b.svc.cluster.local:8080/healthz \
  || echo "blocked, as expected"
```

The `curl` should time out or be refused, because the default-deny
policy in `team-b` allows no ingress. Now confirm the *allowed*
path still works — team A reaching its own Service:

```bash
kubectl exec -n team-a deploy/demo-a -- \
  curl -s http://demo-a.team-a.svc.cluster.local:8080/healthz
```

That one answers, because traffic inside a namespace is allowed by
the policy in this lab. Check DNS still resolves while you are
there — the allow-DNS rule is what keeps it working:

```bash
kubectl exec -n team-a deploy/demo-a -- nslookup demo-a.team-a.svc.cluster.local
```

### 4. Hit the quota on purpose

Team B's quota allows 2 CPU in total. Try to scale its Deployment
past the cap:

```bash
kubectl scale deploy/demo-b -n team-b --replicas=6
kubectl get pods -n team-b
kubectl describe quota team-b-quota -n team-b
```

Some pods stay `Pending`: the quota blocks the extra replicas, it
does not evict the running ones. That is the behaviour you want —
a runaway scale-up hurts the tenant that caused it, not the other
team. Scale back down:

```bash
kubectl scale deploy/demo-b -n team-b --replicas=2
```

### 5. Watch the LimitRange fill in defaults

Create a pod with no resource requests at all and see what it gets:

```bash
kubectl run bare-pod -n team-a --image=nginx --restart=Never
kubectl describe pod bare-pod -n team-a | grep -A 4 "Limits:"
kubectl delete pod bare-pod -n team-a
```

The LimitRange assigns the defaults from `03-limitrange.yaml`.
Now try a pod that asks for more than the per-container max and
watch the API server refuse it:

```bash
kubectl run greedy-pod -n team-a --image=nginx --restart=Never \
  --requests=cpu=2,memory=4Gi --limits=cpu=4,memory=8Gi
```

The create fails with a LimitRange violation. The request never
reaches the scheduler — the guardrail is enforced at admission.

### 6. Check what alice can and cannot do

The RoleBinding in `06-rbac-team-a.yaml` gives `alice` full access
to pods and Deployments in `team-a` and nothing anywhere else:

```bash
kubectl auth can-i create pods -n team-a --as=alice
kubectl auth can-i create pods -n team-b --as=alice
kubectl auth can-i delete nodes --as=alice
kubectl auth can-i list pods -n team-a --as=alice
```

The first and last answer `yes`; the other two answer `no`. That
is the whole point of namespace-scoped RBAC: a team member is
powerful inside their own namespace and powerless outside it.

### 7. Run the checks

```bash
./scripts/test.sh
```

It verifies both namespaces exist, both quotas are in place and
under their caps, the default-deny policies block cross-namespace
traffic, DNS still resolves, alice's permissions match the Role,
and the LimitRange defaults are applied to a fresh pod.

### 8. Try the quota test script

```bash
./scripts/quota-test.sh
```

It scales team-b past its quota, confirms the extra pods stay
pending, and scales back down. Use it whenever you change a quota
value to prove the new cap actually bites.

## Tasks

1. **Give team-b a way in.** Team A needs to call one endpoint on
   team B. Write a NetworkPolicy in `team-b` that allows ingress
   from pods labelled `app=demo-a` in namespace `team-a` on port
   8080 only, and nothing else. Prove it works with `curl` from a
   team-a pod, and prove a pod without that label is still blocked.
2. **Tighten team-b.** Its quota is 2 CPU but its Deployment asks
   for almost nothing per pod. Lower the pod count in the quota to
   3 and the CPU cap to 1, then find the smallest replica count
   that still serves traffic. What breaks first — the pod count
   or the CPU cap?
3. **A third tenant.** Add `team-c` with its own namespace, a
   quota of 1 CPU / 2 Gi / 3 pods, a default-deny policy, and a
   RoleBinding for `carol`. What do you have to copy, and what
   would you template (Helm, kustomize) if there were twenty
   teams instead of three?
4. **Priority under pressure.** Fill the cluster with a low-priority
   Deployment that requests most of the node's CPU, then scale
   team-a (high priority) up. Which pods get evicted, and does the
   quota still protect team-b while it happens?
5. **Audit the boundaries.** List every way a team-a pod could
   still reach team-b's data that NetworkPolicy does not cover
   (hint: the API server, shared volumes, the node's host
   network). Which of those need a different control, and which
   one is it?

## Cleanup

```bash
kind delete cluster --name lab-multitenant
```

## Notes

- NetworkPolicy only works if the cluster has a CNI that enforces
  it. kind's default CNI does not; `setup.sh` installs Calico in
  policy-only mode for that reason. On a managed cluster, check
  whether your CNI enforces policies before trusting them.
- A ResourceQuota counts *requests*, not actual usage. A pod that
  requests 100 m CPU and uses 900 m still only counts 100 m
  against the quota — that is why the LimitRange matters alongside
  it.
- `kubectl auth can-i --as=alice` checks the authorisation chain
  without needing a real user called alice. For a real cluster,
  bind the Role to the team's actual group from your identity
  provider instead of a username.
- Default-deny on egress breaks DNS unless you allow it, which is
  why `05-networkpolicy-allow-dns.yaml` exists. Forgetting that
  rule is the most common first mistake with NetworkPolicy, and
  the symptom is pods that cannot resolve anything at all.
- Quotas, LimitRanges and NetworkPolicies are all namespace-scoped.
  Nothing in this lab protects the cluster itself — a tenant that
  creates thousands of namespaces is a different problem, and it
  needs admission control or a platform layer on top.
