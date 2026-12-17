#!/usr/bin/env bash
# Push N jobs (default 25) onto the Redis list the workers
# consume and KEDA watches.
set -euo pipefail

COUNT="${1:-25}"
NS=keda-lab

# One RPUSH with all job names, so the queue depth jumps in a
# single step and KEDA sees the full signal at once.
JOBS=()
for i in $(seq 1 "$COUNT"); do
  JOBS+=("job-$(date +%s)-$i")
done

kubectl exec -n "$NS" deploy/redis -- \
  redis-cli RPUSH jobs "${JOBS[@]}" >/dev/null

echo "queued $COUNT jobs; depth now:"
kubectl exec -n "$NS" deploy/redis -- redis-cli LLEN jobs
