#!/usr/bin/env bash
# Full backup/restore loop in a throwaway namespace:
# write a note, back it up, delete the namespace, restore, verify the
# note survived. Leaves the main backup-demo namespace untouched.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"
VELERO_BIN="${VELERO_BIN:-$HOME/.local/bin/velero}"
NS="backup-test"
MARKER="velero-test-note-$$"

fail() { echo "FAIL: $*" >&2; exit 1; }
cleanup() {
  kubectl delete namespace "$NS" --ignore-not-found >/dev/null 2>&1 || true
  "$VELERO_BIN" backup delete "test-backup-$$" --confirm >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "==> Creating throwaway namespace $NS ..."
kubectl create namespace "$NS" >/dev/null
sed "s/namespace: backup-demo/namespace: $NS/" \
  "$MANIFESTS/02-demo.yaml" | kubectl apply -f - >/dev/null
kubectl wait --namespace "$NS" \
  --for=condition=available deployment/demo \
  --timeout=180s

echo "==> Writing a marker note ..."
kubectl port-forward svc/demo -n "$NS" 18080:8080 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill $PF_PID 2>/dev/null || true; cleanup' EXIT
for _ in $(seq 1 30); do
  curl -s http://localhost:18080/ >/dev/null 2>&1 && break
  sleep 2
done
curl -s -X POST http://localhost:18080/notes -H 'Content-Type: application/json' \
  -d "{\"text\": \"$MARKER\"}" >/dev/null \
  || fail "could not write the marker note"
kill $PF_PID 2>/dev/null || true
trap cleanup EXIT

echo "==> Backing up $NS ..."
"$VELERO_BIN" backup create "test-backup-$$" --include-namespaces "$NS" >/dev/null
for _ in $(seq 1 60); do
  phase="$("$VELERO_BIN" backup get "test-backup-$$" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
  [ "$phase" = "Completed" ] && break
  [ "$phase" = "Failed" ] || [ "$phase" = "PartiallyFailed" ] && fail "backup ended $phase"
  sleep 5
done
[ "$phase" = "Completed" ] || fail "backup did not complete (phase=$phase)"
echo "    backup completed"

echo "==> Deleting the namespace (the disaster) ..."
kubectl delete namespace "$NS" --wait=true >/dev/null

echo "==> Restoring ..."
"$VELERO_BIN" restore create --from-backup "test-backup-$$" >/dev/null
for _ in $(seq 1 60); do
  phase="$("$VELERO_BIN" restore get --from-backup "test-backup-$$" -o jsonpath='{.items[0].status.phase}' 2>/dev/null || true)"
  [ "$phase" = "Completed" ] && break
  [ "$phase" = "Failed" ] || [ "$phase" = "PartiallyFailed" ] && fail "restore ended $phase"
  sleep 5
done
[ "$phase" = "Completed" ] || fail "restore did not complete (phase=$phase)"
kubectl wait --namespace "$NS" \
  --for=condition=available deployment/demo \
  --timeout=180s

echo "==> Verifying the marker note survived ..."
kubectl port-forward svc/demo -n "$NS" 18080:8080 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill $PF_PID 2>/dev/null || true; cleanup' EXIT
for _ in $(seq 1 30); do
  curl -s http://localhost:18080/ >/dev/null 2>&1 && break
  sleep 2
done
notes="$(curl -s http://localhost:18080/notes)"
echo "$notes" | grep -q "$MARKER" \
  || fail "marker note missing after restore: $notes"
echo "    ok (note survived the restore)"

echo
echo "All backup/restore checks passed."
