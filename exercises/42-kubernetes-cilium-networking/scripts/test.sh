#!/usr/bin/env bash
# Verifies the Cilium lab behaviour end to end:
#  - GET /api/hello works before and after the policies
#  - POST /api/admin is blocked (403) once the L7 policy is applied
#  - egress to the internet is blocked once the egress policy is applied
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXERCISE_DIR="$(dirname "$SCRIPT_DIR")"
NS=cilium-lab

curl_front() { kubectl exec -n "$NS" deploy/frontend -- curl -s "$@"; }
curl_code()  { kubectl exec -n "$NS" deploy/frontend -- curl -s -o /dev/null -w '%{http_code}' "$@"; }

echo "== no policies yet: everything allowed =="
[ "$(curl_front http://backend:8080/api/hello)" = '{"message": "hello from the backend"}' ] \
  || { echo "FAIL: GET /api/hello before policies" >&2; exit 1; }
[ "$(curl_code -X POST http://backend:8080/api/admin -d '{}')" = "200" ] \
  || { echo "FAIL: POST /api/admin should succeed before policies" >&2; exit 1; }
echo "ok"

echo "== apply L7 policy =="
kubectl apply -f "$EXERCISE_DIR/manifests/03-cilium-l7-policy.yaml"
sleep 5
[ "$(curl_front http://backend:8080/api/hello)" = '{"message": "hello from the backend"}' ] \
  || { echo "FAIL: GET /api/hello after L7 policy" >&2; exit 1; }
[ "$(curl_code -X POST http://backend:8080/api/admin -d '{}')" = "403" ] \
  || { echo "FAIL: POST /api/admin should be 403 after L7 policy" >&2; exit 1; }
echo "ok"

echo "== apply egress policy =="
kubectl apply -f "$EXERCISE_DIR/manifests/04-cilium-dns-policy.yaml"
sleep 5
[ "$(curl_front http://backend:8080/api/hello)" = '{"message": "hello from the backend"}' ] \
  || { echo "FAIL: GET /api/hello after egress policy (DNS broken?)" >&2; exit 1; }
if curl_front -m 5 https://example.com >/dev/null 2>&1; then
  echo "FAIL: egress to the internet should be blocked" >&2; exit 1
fi
echo "ok"

echo "All checks passed."
