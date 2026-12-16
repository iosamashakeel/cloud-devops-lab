#!/usr/bin/env bash
# Verify the three facts of this exercise:
#   1. the shell-less app is healthy,
#   2. kubectl exec into the app container fails (no shell),
#   3. an ephemeral debug container can still reach the app
#      over localhost and see its process via --target.
set -euo pipefail

NS=debug-lab
POD=$(kubectl get pod -n "$NS" -l app=web \
  -o jsonpath='{.items[0].metadata.name}')
echo "pod: $POD"

# 1. App healthy, checked from outside via port-forward.
kubectl port-forward -n "$NS" svc/web 18080:80 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill "$PF_PID" 2>/dev/null || true' EXIT
for _ in $(seq 1 20); do
  curl -sf localhost:18080/healthz >/dev/null && break
  sleep 0.5
done
curl -sf localhost:18080/healthz | grep -q '"status": "ok"'
echo "ok: app answers /healthz"

# 2. No shell in the app container: exec must fail.
if kubectl exec -n "$NS" "$POD" -c web -- sh -c 'echo hi' 2>/dev/null; then
  echo "FAIL: exec into the app container unexpectedly worked" >&2
  exit 1
fi
echo "ok: kubectl exec into the app container fails (no shell)"

# 3. Ephemeral container, non-interactive: start it sleeping,
# wait until it runs, then exec into it. --target=web shares
# the app container's process namespace.
kubectl debug -n "$NS" "$POD" \
  --image=busybox:1.36 --target=web --container=debugger \
  -- sleep 3600 >/dev/null

for _ in $(seq 1 30); do
  STATE=$(kubectl get pod -n "$NS" "$POD" \
    -o jsonpath='{.status.ephemeralContainerStatuses[?(@.name=="debugger")].state.running}' \
    2>/dev/null || true)
  [ -n "$STATE" ] && break
  sleep 2
done
[ -n "${STATE:-}" ] || { echo "FAIL: debugger never started" >&2; exit 1; }

# Same network namespace: the app is on localhost.
kubectl exec -n "$NS" "$POD" -c debugger -- \
  wget -qO- localhost:8080/healthz | grep -q '"status": "ok"'
echo "ok: ephemeral container reaches the app on localhost:8080"

# Shared process namespace: PID 1 is the Python app, and its
# filesystem is visible through /proc/1/root.
kubectl exec -n "$NS" "$POD" -c debugger -- \
  sh -c 'tr "\0" " " < /proc/1/cmdline' | grep -q "server.py"
kubectl exec -n "$NS" "$POD" -c debugger -- \
  ls /proc/1/root/app | grep -qx "server.py"
echo "ok: --target exposes the app process and its filesystem"

echo "All checks passed."
echo "Note: the 'debugger' ephemeral container stays on the pod"
echo "until the pod is deleted - it cannot be removed."
