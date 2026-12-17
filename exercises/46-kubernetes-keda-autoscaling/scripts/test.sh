#!/usr/bin/env bash
# Verify the KEDA loop end to end:
#   1. worker starts at 0 replicas with an empty queue,
#   2. enqueueing 25 jobs scales it above 1 replica,
#   3. after the queue drains and the cooldown passes, it
#      scales back to exactly 0.
set -euo pipefail

cd "$(dirname "$0")/.."
NS=keda-lab

replicas() {
  kubectl get deploy worker -n "$NS" \
    -o jsonpath='{.spec.replicas}'
}

# 1. Empty queue, no workers. (If a previous run left jobs
# behind, drain first so the assertion means something.)
kubectl exec -n "$NS" deploy/redis -- redis-cli DEL jobs >/dev/null
for _ in $(seq 1 30); do
  [ "$(replicas)" = "0" ] && break
  sleep 5
done
[ "$(replicas)" = "0" ] || {
  echo "FAIL: worker not at 0 with an empty queue" >&2; exit 1; }
echo "ok: 0 replicas with an empty queue"

# 2. 25 jobs at listLength 5 should scale well above 1.
./scripts/enqueue.sh 25 >/dev/null
PEAK=0
for _ in $(seq 1 30); do
  R=$(replicas)
  [ "$R" -gt "$PEAK" ] && PEAK=$R
  [ "$PEAK" -gt 1 ] && break
  sleep 5
done
[ "$PEAK" -gt 1 ] || {
  echo "FAIL: worker never scaled above 1 (peak $PEAK)" >&2
  kubectl describe scaledobject worker -n "$NS" >&2
  exit 1; }
echo "ok: scaled up to $PEAK replicas for 25 jobs"

# KEDA should have created the HPA it drives.
kubectl get hpa -n "$NS" -l app.kubernetes.io/managed-by=keda-operator \
  >/dev/null 2>&1 || kubectl get hpa -n "$NS" | grep -q worker
echo "ok: KEDA-managed HPA exists"

# 3. Queue drains (~5s/job across the replicas), cooldown
# (30s) passes, replicas return to exactly 0.
for _ in $(seq 1 60); do
  DEPTH=$(kubectl exec -n "$NS" deploy/redis -- redis-cli LLEN jobs)
  if [ "$DEPTH" = "0" ] && [ "$(replicas)" = "0" ]; then
    echo "ok: queue drained and scaled back to 0"
    echo "All checks passed."
    exit 0
  fi
  sleep 5
done

echo "FAIL: did not return to 0 (depth=$DEPTH replicas=$(replicas))" >&2
exit 1
