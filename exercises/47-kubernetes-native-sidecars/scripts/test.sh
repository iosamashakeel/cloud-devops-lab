#!/usr/bin/env bash
# Verify the native-sidecar behaviour end to end:
#   1. the shipper is running as an init container with
#      restartPolicy: Always (not as a regular container),
#   2. traffic to the app shows up in the shipper's log,
#   3. a Job with the same sidecar actually completes, which
#      an old-style sidecar would prevent forever.
set -euo pipefail

cd "$(dirname "$0")/.."
NS=sidecar-lab

# 1. Sidecar shape: init container, restartPolicy Always.
POLICY=$(kubectl get deploy web -n "$NS" \
  -o jsonpath='{.spec.template.spec.initContainers[?(@.name=="log-shipper")].restartPolicy}')
[ "$POLICY" = "Always" ] || {
  echo "FAIL: log-shipper restartPolicy is '$POLICY', want Always" >&2; exit 1; }
echo "ok: log-shipper is a native sidecar (init container, restartPolicy: Always)"

kubectl wait --for=condition=Available -n "$NS" \
  deployment/web --timeout=120s >/dev/null

# 2. Hit the app, then the request line must appear as
#    "shipped:" in the sidecar's log.
kubectl exec -n "$NS" deploy/web -c web -- python3 -c \
  "import urllib.request; urllib.request.urlopen('http://localhost:8080/')" \
  >/dev/null
FOUND=""
for _ in $(seq 1 20); do
  if kubectl logs -n "$NS" deploy/web -c log-shipper 2>/dev/null \
       | grep -q "shipped:.*GET / 200"; then
    FOUND=1; break
  fi
  sleep 1
done
[ -n "$FOUND" ] || {
  echo "FAIL: request never appeared in shipper log" >&2
  kubectl logs -n "$NS" deploy/web -c log-shipper >&2 || true
  exit 1; }
echo "ok: app request line was shipped by the sidecar"

# 3. The Job must complete: main container exits, Kubernetes
#    terminates the sidecar, pod reaches Succeeded.
kubectl delete job batch-report -n "$NS" --ignore-not-found >/dev/null
kubectl apply -f manifests/02-job.yaml >/dev/null
kubectl wait --for=condition=Complete -n "$NS" \
  job/batch-report --timeout=120s >/dev/null || {
  echo "FAIL: job did not complete (sidecar blocking?)" >&2
  kubectl get pods -n "$NS" -l app=batch-report >&2
  exit 1; }
echo "ok: job completed with a native sidecar attached"

# The shipper should have shipped the final line too, proving
# it was terminated after the main container, not before.
POD=$(kubectl get pods -n "$NS" -l app=batch-report \
  -o jsonpath='{.items[0].metadata.name}')
kubectl logs -n "$NS" "$POD" -c log-shipper \
  | grep -q "shipped:.*batch finished" || {
  echo "FAIL: final batch line missing from shipper log" >&2
  kubectl logs -n "$NS" "$POD" -c log-shipper >&2 || true
  exit 1; }
echo "ok: sidecar shipped the final line before terminating"

echo "All checks passed."
