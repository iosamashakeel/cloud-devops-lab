# Exercise 34 — GitOps with Argo CD

Manage a Kubernetes application the GitOps way: the desired state lives in
git, and [Argo CD](https://argo-cd.readthedocs.io/) continuously reconciles
the cluster towards it. You change a file, commit, push — Argo CD notices
and syncs. Somebody edits a Deployment by hand with `kubectl`? Argo CD
puts it back. That loop is the whole point of GitOps: git is the single
source of truth, and the cluster is just a reflection of it.

This exercise uses the lab repo itself as the git source, so the Application
points at `exercises/34-kubernetes-gitops-argocd/gitops/overlays/dev` in
`github.com/iosamashakeel/cloud-devops-lab`. A Kustomize base defines the
demo app once; `dev` and `staging` overlays change only the replica count
and the version label.

## What you will learn

- The GitOps loop: desired state in git, Argo CD as the reconciler.
- Argo CD's core resources: `Application` and `AppProject`.
- Automated sync with prune and self-heal, and what each one protects
  against.
- Kustomize bases and overlays as the "one app, many environments" pattern.
- Drift detection: what happens when the live state stops matching git.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`
- A machine that can run kind (the scripts do not need a cloud account)
- This exercise pushed to GitHub first: the Application reads its manifests
  from the public repo, so run `setup.sh` after this exercise is on `main`.

## Steps

### 1. Create the cluster and install Argo CD

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-gitops`, builds the demo image,
installs Argo CD (v2.13.3), then applies the lab manifests:

| File | What it does |
| --- | --- |
| `manifests/00-namespace.yaml` | `argocd` and `gitops-demo` namespaces |
| `manifests/01-appproject.yaml` | `AppProject` limiting sources and destinations |
| `manifests/02-application.yaml` | `Application` pointing at the dev overlay in git |

The Application has automated sync with prune and self-heal enabled, so
anything you change in git lands in the cluster, anything deleted from git
is removed, and any manual `kubectl` edit gets reverted.

### 2. Open the Argo CD UI

```bash
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Then open <https://localhost:8080> in your browser (accept the self-signed
certificate). Log in as `admin` with this password:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d; echo
```

You should see the `gitops-demo` application `Synced` and `Healthy`.

### 3. Try the app

```bash
kubectl port-forward svc/demo -n gitops-demo 8081:8080
curl http://localhost:8081/
```

The response is JSON with the serving `version`, pod name and path.

### 4. Run the checks

```bash
./scripts/test.sh
```

It asserts the Application is `Synced` and `Healthy`, the Deployment is
available, and the app answers with the `dev` version.

## Tasks

1. **Make a git change.** Edit `gitops/overlays/dev/kustomization.yaml`,
   change the `APP_VERSION` value from `dev` to `dev-v2`, commit and push.
   Watch the Application in the UI (or `kubectl get application -n argocd`)
   pick the change up and sync it. How long did it take, and why?
2. **Cause drift on purpose.** `kubectl scale deployment demo -n gitops-demo
   --replicas=5`, then watch the replica count. What puts it back, and
   roughly how fast? Now turn self-heal off in `02-application.yaml` and
   repeat: what changes?
3. **Delete something from git.** Remove the Service from
   `gitops/base/service.yaml` (and from the base kustomization), commit and
   push. What happens to the Service in the cluster? Which sync option is
   responsible, and what would happen with it off?
4. **Switch environments.** Change the Application's `path` to
   `exercises/34-kubernetes-gitops-argocd/gitops/overlays/staging` and
   re-apply it. How many replicas does the Deployment get now, and what
   version does the app report?
5. **Read the AppProject.** Open `manifests/01-appproject.yaml`. Which
   repositories may this project sync from, and which namespaces may it
   deploy into? Try creating an Application outside those limits and see
   what Argo CD says.

## Cleanup

```bash
kind delete cluster --name lab-gitops
```

## Notes

- Argo CD polls git every 3 minutes by default; that is why a committed
  change does not appear instantly. The UI has a "Refresh" button if you
  do not want to wait.
- The demo image (`lab-demo:34`) is built and loaded into kind by
  `setup.sh`; the base Deployment references it with
  `imagePullPolicy: IfNotPresent`, so Argo CD never tries to pull it from
  a registry.
- `kubectl get application -n argocd` shows sync and health status from
  the command line, without opening the UI.
