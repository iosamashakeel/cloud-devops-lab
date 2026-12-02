#!/usr/bin/env bash
# Smoke-test the GitOps lab. Expects the demo Service to be port-forwarded
# to localhost:8081 (see the end of setup.sh).
set -euo pipefail

BASE="${BASE_URL:-http://localhost:8081}"

fail() { echo "FAIL: $*" >&2; exit 1; }

echo "==> Application should be Synced and Healthy ..."
sync="$(kubectl get application gitops-demo -n argocd -o jsonpath='{.status.sync.status}')"
health="$(kubectl get application gitops-demo -n argocd -o jsonpath='{.status.health.status}')"
echo "    sync=$sync health=$health"
[ "$sync" = "Synced" ] || fail "application sync status is '$sync', expected Synced"
[ "$health" = "Healthy" ] || fail "application health is '$health', expected Healthy"
echo "    ok"

echo "==> Demo deployment should be available ..."
kubectl wait --namespace gitops-demo \
  --for=condition=available deployment/demo \
  --timeout=120s
echo "    ok"

echo "==> App should answer with the dev version ..."
ver="$(curl -s "$BASE/" | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"
[ "$ver" = "dev" ] || fail "app returned version '$ver', expected dev"
echo "    ok (version=$ver)"

echo
echo "All GitOps checks passed."
