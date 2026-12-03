# Exercise 35 — Kubernetes Backup and Restore with Velero

Backups are the part of Kubernetes nobody thinks about until the day
something gets deleted. [Velero](https://velero.io/) is the standard tool
for the job: it snapshots your cluster resources (Deployments, Services,
ConfigMaps, PVCs) into object storage and can restore them into the same
cluster — or a different one. That second part is what makes it more than
a safety net: it is also how you move workloads between clusters.

This exercise runs everything locally. A kind cluster hosts a small demo
app that writes notes to a PersistentVolume, a MinIO server plays the role
of S3-compatible object storage, and Velero backs the app up, watches you
delete it, and brings it back — data included.

## What you will learn

- What Velero backs up (cluster resources) versus what it restores, and
  where the data actually lives.
- Velero's two storage concepts: a BackupStorageLocation and a
  VolumeSnapshotLocation — and why this lab sets snapshots off.
- On-demand backups versus scheduled backups.
- How file-system backup (formerly "restic", now "Kopia" / pod volume
  backup) captures PVC contents without a cloud snapshotter.
- Restore as disaster recovery: delete a namespace, restore it, and
  verify the data survived.

## Prerequisites

- `docker`, `kind`, `kubectl`, `curl`, `python3`
- A machine that can run kind (the scripts do not need a cloud account)
- About 5 minutes for the cluster and Velero install

## Steps

### 1. Create the cluster and install everything

```bash
./scripts/setup.sh
```

This creates a kind cluster called `lab-backup`, builds the demo image,
starts MinIO as the object store, installs Velero (v1.14.1) with the AWS
plugin pointed at MinIO, enables pod volume backup, and deploys the demo
app into the `backup-demo` namespace. The demo app stores its notes on a
PVC so a restore has real data to prove.

| File | What it does |
| --- | --- |
| `manifests/00-namespace.yaml` | `velero` and `backup-demo` namespaces |
| `manifests/01-minio.yaml` | MinIO Deployment, Service and a bucket-creation Job |
| `manifests/02-demo.yaml` | Demo app Deployment + Service + PVC |
| `manifests/03-schedule.yaml` | Daily Velero Schedule for the demo namespace |

Velero's credentials and the MinIO endpoint live in `velero`'s
`credentials-velero` Secret, created by `setup.sh` from the same MinIO
access key the bucket Job uses.

### 2. Write some data, then back it up

Add a couple of notes through the app (the port-forward is printed at the
end of `setup.sh`):

```bash
curl -X POST http://localhost:8080/notes -H 'Content-Type: application/json' \
  -d '{"text": "first note before the disaster"}'
curl http://localhost:8080/notes
```

Take an on-demand backup:

```bash
velero backup create demo-backup --include-namespaces backup-demo
velero backup describe demo-backup
```

Wait for `Phase: Completed`. The Schedule in `03-schedule.yaml` also takes
a backup every night at 02:00 — check it with `velero schedule get`.

### 3. Cause the disaster

```bash
kubectl delete namespace backup-demo
kubectl get pods -n backup-demo   # nothing left
```

### 4. Restore

```bash
velero restore create --from-backup demo-backup
velero restore describe demo-backup-*   # wait for Phase: Completed
kubectl port-forward svc/demo -n backup-demo 8080:8080
curl http://localhost:8080/notes
```

Your notes are back. That is the whole exercise, and it is also the whole
point of backups: the restore is the product, the backup is just the
prerequisite.

### 5. Run the checks

```bash
./scripts/test.sh
```

It runs the full loop itself (backup, delete, restore) against a throwaway
namespace and asserts the notes survive.

## Tasks

1. **Restore to a different namespace.** Velero restores support
   `--namespace-mappings backup-demo:backup-demo-copy`. Restore the same
   backup into a new namespace and check both copies serve the same notes.
   When would you use this instead of an in-place restore?
2. **Exclude something from the backup.** Add `--exclude-resources
   configmaps` to a backup and inspect what the restore is missing. Which
   resources are safe to exclude, and which ones would break the app?
3. **Look inside the backup.** `velero backup download demo-backup` gives
   you a tarball of the backed-up manifests. Open it: what does Velero
   store for the Deployment, and where is the PVC data?
4. **Break the schedule.** Change `03-schedule.yaml` to run every hour and
   re-apply it. Then check `velero backup get` after an hour — or cheat by
   changing the cron expression to `*/5 * * * *` and watching backups
   appear. What does the `ttl` in the Schedule do to old backups?
5. **Think about the real world.** In this lab MinIO runs inside the same
   cluster you are backing up. Why is that a bad idea in production, and
   what would you change (think: separate cluster, separate cloud account,
   object locking)?

## Cleanup

```bash
kind delete cluster --name lab-backup
```

## Notes

- Velero's pod volume backup (the `default-volumes-to-fs-backup` opt-in on
  the Deployment, or the `--default-volumes-to-fs-backup` install flag) is
  what copies the PVC contents into object storage. Without it, Velero
  restores the PVC object but the data is gone — the classic first-timer
  mistake this exercise is built to demonstrate.
- `velero backup logs demo-backup` is the first place to look when a
  backup is stuck in `InProgress` or fails.
- The MinIO console is available at <http://localhost:9001> (user
  `minioadmin`, password `minioadmin`) while the port-forward from
  `setup.sh` is running; the `velero` bucket shows the backup tarballs.
