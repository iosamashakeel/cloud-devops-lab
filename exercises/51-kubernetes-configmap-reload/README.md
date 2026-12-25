# Exercise 51 — ConfigMap reload: env vars vs mounted files

You edit a ConfigMap, `kubectl apply` succeeds, and the app
keeps serving the old values. Nothing is broken — you have
just met the two very different ways configuration reaches a
pod:

- **Environment variables are frozen at container start.**
  A value injected with `env.valueFrom` or `envFrom` is copied
  into the process environment once. Editing the ConfigMap
  afterwards changes nothing in the running pod. Only a new
  pod (rollout restart, reschedule, crash) picks it up.
- **Mounted ConfigMap files are updated in place.** The
  kubelet periodically syncs the volume, so the file content
  changes under the running container — *unless* you mount it
  with `subPath`, which pins the file as it was at start and
  never updates. That one-word difference is a classic
  production gotcha.
- **The app still has to notice.** Kubernetes swaps the file;
  it does not restart your process or send a signal. The app
  must re-read the file, watch it, or poll its checksum.

This exercise runs one small app that reads the same
ConfigMap both ways, so you can watch the file value change
live while the env value stays stale until a restart.

## What you will learn

- Why env-injected config never updates in a running pod.
- How kubelet volume sync updates mounted ConfigMap files
  (atomically, via the `..data` symlink swap), and why it can
  take up to about a minute.
- Why `subPath` mounts silently opt out of those updates.
- The checksum-annotation pattern Helm and Kustomize use to
  force a rolling update when config changes:
  `checksum/config: {{ include "chart.configmap" . | sha256sum }}`
  on the pod template. Change the ConfigMap, the hash
  changes, the template changes, Kubernetes rolls the pods.
- When to prefer each approach: live file reload for
  feature flags and tuning knobs, rollout-on-change for
  anything the app only reads at startup, and
  `immutable: true` ConfigMaps (new name per version) when
  you want config changes to be explicit, auditable rollouts.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`

## Steps

### 1. Start the cluster and app

```bash
./scripts/setup.sh
kubectl port-forward -n config-lab svc/config-app 8080:80 &
curl -s localhost:8080/config
```

Both `greeting_from_env` and `greeting_from_file` say
`hello-v1`, and `config_version` is `1`. The app reads the
env var once at startup and re-reads
`/etc/app-config/config.json` on every request, reporting the
file's SHA-256 prefix so you can see the content change even
if a value looks similar.

### 2. Change the ConfigMap and watch only half of it land

```bash
./scripts/update-config.sh hello-v2 2
curl -s localhost:8080/config
```

`update-config.sh` patches the ConfigMap, then polls the app
until the mounted file shows the new version (kubelet sync is
not instant — allow up to ~90 seconds). When it returns,
`greeting_from_file` is `hello-v2` but `greeting_from_env`
still says `hello-v1`. Same ConfigMap, two delivery paths,
two different answers. The pod was never restarted:
`kubectl get pods -n config-lab` shows the same pod name and
age throughout.

Look at how the update arrives:

```bash
pod=$(kubectl get pod -n config-lab -l app=config-app \
  -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n config-lab "$pod" -- ls -la /etc/app-config/
```

`config.json` is a symlink into a timestamped `..data`
directory. The kubelet writes the new content beside the old
and swaps the symlink, so a reader never sees a half-written
file. This is also why file-watching code must watch the
directory (or re-read on each use), not hold an open handle
to the old inode.

### 3. Restart to pick up the env value

```bash
kubectl rollout restart deployment/config-app -n config-lab
kubectl rollout status deployment/config-app -n config-lab
curl -s localhost:8080/config
```

Now both values say `hello-v2`. A rollout is the only way
env-injected config changes — which is fine, as long as
something actually triggers the rollout when the ConfigMap
changes. Bare `kubectl apply` of a ConfigMap does not.

### 4. Run the automated checks

```bash
./scripts/test.sh
```

The test patches the ConfigMap with a unique value, asserts
the mounted file updates while the env value stays stale,
then restarts the deployment and asserts both agree. It is
safe to run repeatedly.

## Tasks

1. Add `subPath: config.json` to the volume mount, re-apply,
   and repeat step 2. The file now never updates either.
   When is `subPath` still the right tool? (Hint: mounting a
   single file into a directory that already has content you
   must not shadow.)
2. Implement the checksum pattern by hand: compute
   `kubectl get configmap app-config -n config-lab -o yaml | sha256sum`,
   put it in a `checksum/config` annotation on the pod
   template in `02-deployment.yaml`, and note what happens on
   the next config change when you update the annotation to
   match. How do Helm and Kustomize automate exactly this?
3. Mark the ConfigMap `immutable: true` and try to patch it.
   Kubernetes refuses. What workflow does that force, and why
   do large clusters prefer it? (Hint: kubelet no longer
   watches immutable ConfigMaps, and a new name means the
   rollout — and the rollback — is explicit.)
4. The app re-reads the file on every request. What are the
   trade-offs versus watching the directory with inotify, or
   polling the checksum every few seconds and only re-parsing
   on change? Which would you pick for a config file read on
   a hot path?

## Cleanup

```bash
kind delete cluster --name config-lab
```
