#!/usr/bin/env bash
# Verify the tracing lab: pods ready, checkout works, and Jaeger
# actually received traces for the web service.
set -euo pipefail

NAMESPACE="observability"
JAEGER_API="http://localhost:16686/api/traces"

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "OK: $*"; }

echo "==> Checking pods ..."
kubectl wait --namespace "$NAMESPACE" \
  --for=condition=Ready pod -l app=web --timeout=180s \
  || fail "web pod not ready"
kubectl wait --namespace "$NAMESPACE" \
  --for=condition=Ready pod -l app=api --timeout=180s \
  || fail "api pod not ready"
kubectl wait --namespace "$NAMESPACE" \
  --for=condition=Ready pod -l app=jaeger --timeout=180s \
  || fail "jaeger pod not ready"
ok "all pods ready"

echo "==> Generating traffic (10 checkouts) ..."
for i in $(seq 1 10); do
  code=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8080/checkout)
  [ "$code" = "200" ] || fail "checkout returned HTTP $code"
done
ok "10 checkouts returned HTTP 200"

echo "==> Waiting for spans to reach Jaeger (batching takes a few seconds) ..."
sleep 10

echo "==> Querying Jaeger for web traces ..."
count=$(curl -s "$JAEGER_API?service=web&limit=20" | jq '.data | length')
[ -n "$count" ] && [ "$count" -gt 0 ] || fail "no traces found for service 'web'"
ok "Jaeger has $count trace(s) for service 'web'"

echo "==> Checking a trace has spans from both services ..."
spans=$(curl -s "$JAEGER_API?service=web&limit=1" | jq -r '.data[0].spans[].process.serviceName' | sort -u | tr '\n' ' ')
echo "    services in trace: $spans"
echo "$spans" | grep -q "web" || fail "no web span in trace"
echo "$spans" | grep -q "api" || fail "no api span in trace (context propagation broken?)"
ok "trace spans both web and api"

echo
echo "All checks passed. Open http://localhost:16686 and find traces for service 'web'."
