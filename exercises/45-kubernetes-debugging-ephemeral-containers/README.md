# Exercise 45 — Debugging with ephemeral containers

A hardened production image usually has no shell, no `curl`, no
package manager — sometimes nothing but the application binary.
That is good for security and terrible for the moment something
breaks at 2 a.m. and `kubectl exec` answers with:

```
OCI runtime exec failed: exec: "sh": executable file not found in $PATH
```

Ephemeral containers (GA since Kubernetes 1.25) are the answer.
They are temporary containers injected into an *already running*
pod, purely for debugging. The pod is not restarted, the app
container is untouched, and the debug container can bring its
own tools. With `--target` it even shares the process namespace
of the app container, so you can inspect its processes and
filesystem through `/proc/<pid>/root`.

This exercise deploys a deliberately shell-less app (Google
distroless Python image: interpreter + app, nothing else),
proves `kubectl exec` cannot get in, and then debugs it anyway.

## What you will learn

- `kubectl debug` in its three modes: ephemeral container in a
  running pod, a copied pod with changes (`--copy-to`), and a
  node debug pod (`kubectl debug node/...`).
- What `--target=<container>` buys you: a shared process
  namespace, so `ps`, `/proc/1/cmdline` and `/proc/1/root/`
  show the *app's* processes and files, not the debugger's.
- The limits of ephemeral containers: they cannot be removed
  or restarted once added, cannot declare ports or resource
  limits, and do not survive a pod restart. They are a
  debugging tool, never a sidecar substitute.
- Why distroless images shrink attack surface (no shell for an
  attacker either) and how ephemeral containers restore
  debuggability without giving that up.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`
- Kubernetes 1.25+ in the cluster (any recent kind default is
  fine)

## Steps

### 1. Create the cluster and deploy the shell-less app

```bash
./scripts/setup.sh
kubectl get pods -n debug-lab
```

The Deployment runs `app/server.py` on a distroless Python
image. There is no shell in that image at all.

### 2. Try the usual way in — and watch it fail

```bash
POD=$(kubectl get pod -n debug-lab -l app=web \
  -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n debug-lab "$POD" -- sh
kubectl exec -n debug-lab "$POD" -- ls /
```

Both fail: the binaries simply do not exist in the image.
Logs still work (`kubectl logs`), and the app itself is
healthy — check with a port-forward:

```bash
kubectl port-forward -n debug-lab svc/web 8080:80 &
curl -s localhost:8080/healthz
```

### 3. Inject an ephemeral debug container

Interactive, attached straight to a shell:

```bash
kubectl debug -n debug-lab "$POD" -it \
  --image=busybox:1.36 --target=web -- sh
```

Inside, you are in busybox, but thanks to `--target` you share
the process namespace with the app container:

```bash
ps aux                      # PID 1 is the Python app, not sh
cat /proc/1/cmdline | tr '\0' ' '; echo
ls /proc/1/root/app         # the app container's filesystem
wget -qO- localhost:8080/healthz   # same network namespace
cat /proc/1/environ | tr '\0' '\n' # the app's environment
exit
```

Note what you did *not* do: restart the pod, rebuild the
image, or add tools to the production image.

### 4. Check what stuck around

```bash
kubectl describe pod -n debug-lab "$POD" | grep -A5 "Ephemeral Containers"
kubectl get pod -n debug-lab "$POD" \
  -o jsonpath='{.spec.ephemeralContainers[*].name}'; echo
```

The ephemeral container stays listed on the pod for the rest
of the pod's life, even after it exits. You cannot delete it;
the only way to get rid of it is to delete the pod. That is
by design — an audit trail of who debugged what.

### 5. The other two debug modes

Debug a *copy* of the pod when you need to change something
(image, command, resources) without touching the original.
The copy gets no traffic from the Service:

```bash
kubectl debug -n debug-lab "$POD" --copy-to=web-debug -it \
  --image=busybox:1.36 -- sh
kubectl delete pod -n debug-lab web-debug
```

Debug the *node* when the problem is below the pod (disk
pressure, kubelet, container runtime). This creates a
privileged pod with the node's filesystem at `/host`:

```bash
kubectl debug node/debug-lab-control-plane -it \
  --image=busybox:1.36 -- sh
# inside: ls /host, df -h /host, chroot /host
```

Clean the node debug pod up afterwards
(`kubectl get pods -A | grep node-debugger`).

### 6. Run the automated checks

```bash
./scripts/test.sh
```

This asserts the three facts the exercise is about: the app
answers `/healthz`, `kubectl exec` into the app container
fails (no shell), and an ephemeral container can still reach
the app over localhost and see its process.

## Tasks

1. Drop `--target=web` from step 3 and compare `ps aux`. What
   disappears, and why can you still reach `localhost:8080`?
2. Add a second ephemeral container with a different name
   (`--container=netshoot`, image `nicolaka/netshoot`) and run
   `ss -tlnp` / `tcpdump` in it. Which tools does busybox lack
   that you would want in a real incident?
3. Try to give an ephemeral container a resource limit or a
   port via a raw `kubectl patch --subresource=ephemeralcontainers`.
   Read the API error and list which fields are rejected.
4. Break the app on purpose: edit the Deployment to pass a bad
   `PORT` value (`not-a-number`), watch it CrashLoopBackOff,
   and debug the *copy* mode instead — why is an ephemeral
   container useless on a pod that never stays running?
5. Check RBAC: which verb on which subresource does a user
   need to run `kubectl debug` on a pod
   (`kubectl auth can-i update pods/ephemeralcontainers`)?
   Why should this not be granted to everyone in production?

## Cleanup

```bash
kind delete cluster --name debug-lab
```
