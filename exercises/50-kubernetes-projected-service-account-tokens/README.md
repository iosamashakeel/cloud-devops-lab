# Exercise 50 — Projected service account tokens

Every pod gets an identity, whether it needs one or not. By
default Kubernetes mounts a service account token at
`/var/run/secrets/kubernetes.io/serviceaccount/token`, and
older clusters backed that with a Secret that never expired:
copy the file once and you held the pod's identity forever.

Projected tokens fix that. The token is minted for one
audience, lives for about an hour, is bound to the pod (it
stops working when the pod is deleted), and the kubelet
rotates the file in place before it expires. This is also the
mechanism behind cloud workload identity — IRSA on EKS, Workload
Identity on GKE and AKS all hand the pod a projected token
that the cloud provider exchanges for cloud credentials. No
static cloud keys in the cluster.

## What you will learn

- How to turn the default token mount off
  (`automountServiceAccountToken: false`) and opt back in with
  exactly the credential a workload needs.
- What a projected volume is, and how it combines a
  service-account token with downward-API metadata in one
  directory.
- Why `audience` matters: a token minted for `payments-api`
  is rejected by the Kubernetes API, so a leak buys an
  attacker much less.
- Why apps must re-read the token file instead of caching it
  at startup — rotation swaps the file under you.
- How `kubectl create token` mints the same kind of token
  from outside, for CI jobs and debugging.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`

## Steps

### 1. Start the cluster and app

```bash
./scripts/setup.sh
kubectl get pods -n token-lab
kubectl get secrets -n token-lab
```

Note the empty Secret list: there is no long-lived token
Secret for the `api-client` account. The only credential is
the projected file inside the pod.

### 2. Look at the token claims

```bash
kubectl port-forward -n token-lab svc/api-client 8080:80 &
curl -s localhost:8080/token
```

You should see the issuer (the cluster's OIDC issuer URL),
the subject `system:serviceaccount:token-lab:api-client`,
audience `payments-api`, and `seconds_remaining` counting
down from 3600. The app decodes the JWT payload on every
request and never prints the token itself. Decoding is not
verifying — a real API would check the signature against the
issuer's JWKS and reject any audience but its own.

### 3. Check what is actually mounted

```bash
pod=$(kubectl get pod -n token-lab -l app=api-client \
  -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n token-lab "$pod" -- ls -la /var/run/secrets/tokens/
kubectl exec -n token-lab "$pod" -- ls /var/run/secrets/
```

The projected directory holds `api-token`, `pod-name` and
`namespace`, and `api-token` is a symlink into a `..data`
directory — that symlink is what the kubelet swaps atomically
on rotation. And there is no default
`kubernetes.io/serviceaccount` mount, because automount is
off in both the ServiceAccount and the pod spec.

### 4. Mint a token from outside

```bash
./scripts/mint-token.sh
./scripts/mint-token.sh payments-api 10m
```

Same subject, but the lifetime and audience are the ones you
asked for, and this token is not bound to a pod. This is what
a CI pipeline should use instead of a stored kubeconfig or a
long-lived Secret: request a short token at job start, let it
die with the job.

### 5. Run the automated checks

```bash
./scripts/test.sh
```

This asserts the deployment is ready, automount is off, no
long-lived token Secret exists, and the served token carries
the right audience and subject.

## Tasks

1. Delete the pod and watch `seconds_remaining` on the
   replacement: the new pod gets a fresh token with a new
   pod name in the `kubernetes.io` claim. What happens to the
   old token if someone copied it? (Hint: it is bound to the
   deleted pod, so the API server rejects it.)
2. Change `expirationSeconds` to `86400` and re-apply. The
   file now lives a day. Which is the better default for a
   token that leaves the cluster to a cloud provider, and
   why does the kubelet refresh at 80% of lifetime rather
   than at expiry?
3. Add a second projected source: a ConfigMap with a
   `config.json`, mounted next to the token. Projected
   volumes are how you present several sources as one
   directory — when would separate mounts be clearer?
4. Point the audience at the Kubernetes API instead (remove
   the `audience` field) and give the account a Role that can
   list pods. From inside the pod, call
   `https://kubernetes.default.svc/api/v1/namespaces/token-lab/pods`
   with the token. You have just rebuilt the default mount by
   hand — what did the explicit version buy you?

## Cleanup

```bash
kind delete cluster --name token-lab
```
