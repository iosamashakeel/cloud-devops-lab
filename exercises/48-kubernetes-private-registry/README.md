# Exercise 48 — Pulling images from a private registry

Every earlier exercise in this repo used `kind load docker-image`
to sneak a locally built image into the cluster. That works on a
laptop and nowhere else. Real clusters pull images from a
registry, and the moment that registry is private, three things
have to line up before a pod starts:

1. The image reference in the Deployment points at the registry
   (`localhost:5001/registry-demo:1.0.0` here,
   `ghcr.io/you/app:1.0.0` or an ECR/ACR/GAR path at work).
2. The node can reach the registry over the network and trusts
   its TLS certificate (or the registry is explicitly configured
   as an insecure mirror, as we do for the local one).
3. The pod carries credentials the registry accepts. Kubernetes
   passes those through an `imagePullSecret`: a Secret of type
   `kubernetes.io/dockerconfigjson`, referenced either on the pod
   spec or, better, on the pod's ServiceAccount so every pod
   using that account inherits it.

Get any of the three wrong and the pod sits in
`ImagePullBackOff`, which is probably the single most common
"why won't my pod start" state in Kubernetes.

This exercise runs a real local registry next to a kind cluster,
pushes an image to it, and deploys from it the way a production
cluster would — no `kind load` anywhere.

## What you will learn

- How image pulling actually works: who pulls (the kubelet on
  the node, not the API server), and why `imagePullPolicy`
  matters when you reuse a tag.
- How to wire a local registry into kind with a containerd
  mirror patch, the same mechanism used for pull-through caches
  and air-gapped mirrors.
- How `imagePullSecrets` work, why attaching them to a
  ServiceAccount beats repeating them on every Deployment, and
  what the `dockerconfigjson` Secret actually contains.
- How to read an `ImagePullBackOff` event and tell apart the
  four usual causes: wrong reference, missing credentials,
  network/TLS, and rate limiting.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`

## Steps

### 1. Start the registry, cluster and app

```bash
./scripts/setup.sh
kubectl get pods -n registry-lab
curl -s http://localhost:5001/v2/_catalog
```

The catalog call proves the image really lives in the registry
(`registry-demo` is listed). The pod is `Running` even though
nothing was loaded into kind directly: the kubelet pulled
`localhost:5001/registry-demo:1.0.0`, containerd rewrote that
to the `kind-registry` container on the kind network via the
mirror patch in `manifests/kind-config.yaml`, and the pull used
the `regcred` Secret attached to the `web` ServiceAccount.

Note the local registry itself does not check credentials — it
is the open-source `registry:2` image with no auth configured.
The Secret still has to exist and be well-formed for the pull
to be attempted with credentials, and the shape is exactly what
a private GHCR/ECR/Harbor pull needs. In a real setup you would
create the same Secret with a real token:

```bash
kubectl create secret docker-registry regcred \
  --docker-server=ghcr.io \
  --docker-username=<user> \
  --docker-password=<token> \
  -n registry-lab
```

### 2. Look at the pull secret and the ServiceAccount

```bash
kubectl get serviceaccount web -n registry-lab -o yaml
kubectl get secret regcred -n registry-lab -o jsonpath='{.type}'
echo
kubectl get secret regcred -n registry-lab \
  -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d
```

The decoded value is the same JSON Docker writes to
`~/.docker/config.json` after `docker login`. That is all an
imagePullSecret is: a docker config, stored as a Secret, handed
to the kubelet at pull time. Treat it like any other credential
— anyone who can read Secrets in the namespace can pull (and
usually push) with it.

### 3. Ship a new version through the registry

```bash
./scripts/push-new-version.sh
kubectl rollout status -n registry-lab deployment/web
kubectl exec -n registry-lab deploy/web -- python3 -c \
  "import urllib.request; print(urllib.request.urlopen('http://localhost:8080/').read().decode())"
```

The script builds `1.0.1`, pushes it, and points the Deployment
at the new tag. Notice it bumps the tag instead of overwriting
`1.0.0`: with `imagePullPolicy: IfNotPresent` a node that
already has `1.0.0` would never re-pull a mutated tag, so
"push same tag, restart pods" silently runs old code on some
nodes and new code on others. Immutable tags (a version or a
git SHA) are the fix; `Always` is the slower, still racy
alternative.

### 4. Break it on purpose

```bash
kubectl set image -n registry-lab deployment/web \
  web=localhost:5001/registry-demo:9.9.9
kubectl get pods -n registry-lab -w
kubectl describe pod -n registry-lab -l app=web | tail -n 20
```

The new pod goes `ErrImagePull` then `ImagePullBackOff`, and
the event at the bottom says why: `manifest unknown` — the
registry answered, the tag does not exist. Compare that with
the other classic messages:

| Event text contains | Cause |
| --- | --- |
| `manifest unknown` / `not found` | Wrong image name or tag |
| `401 Unauthorized` / `denied` | Missing or wrong imagePullSecret |
| `dial tcp ... i/o timeout` | Node cannot reach the registry |
| `x509: certificate signed by unknown authority` | Registry TLS cert not trusted by the node |
| `429 Too Many Requests` | Registry rate limit (public Docker Hub, usually) |

Fix it by setting the image back:

```bash
kubectl set image -n registry-lab deployment/web \
  web=localhost:5001/registry-demo:1.0.1
kubectl rollout status -n registry-lab deployment/web
```

### 5. Run the automated checks

```bash
./scripts/test.sh
```

This asserts the image is in the registry catalog, the
Deployment references it, the ServiceAccount carries the pull
secret, and the app answers with the expected version.

## Tasks

1. Remove the pull secret from the ServiceAccount
   (`kubectl patch serviceaccount web -n registry-lab -p
   '{"imagePullSecrets":[]}'`), delete the pod, and confirm it
   still starts against this no-auth registry. Then explain to
   yourself why the same change against GHCR would end in
   `401 Unauthorized`. Restore the secret afterwards.
2. Add a second Deployment that uses the default ServiceAccount
   and put `imagePullSecrets` on the pod spec instead. Which
   placement would you pick for a namespace with ten services,
   and why?
3. Push the same image under a second name
   (`localhost:5001/team/registry-demo:1.0.0`) and check
   `curl -s http://localhost:5001/v2/_catalog` again. Registries
   are just namespaced tag stores — there is no "create
   repository" step for the local one, unlike ECR.
4. Change `imagePullPolicy` to `Never` and delete the pod. It
   still runs, because the image is already on the node. Now
   think about what `Never` does on a fresh node in production,
   and why it is only really for kind/minikube workflows.

## Cleanup

```bash
kind delete cluster --name registry-lab
docker rm -f kind-registry
```
