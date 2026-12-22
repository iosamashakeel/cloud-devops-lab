#!/usr/bin/env bash
set -euo pipefail

fail() { echo "FAIL: $1" >&2; exit 1; }

ready=$(kubectl get deployment api-client -n token-lab \
  -o jsonpath='{.status.readyReplicas}')
[ "$ready" = "1" ] || fail "expected 1 ready replica, got ${ready:-0}"

automount=$(kubectl get serviceaccount api-client -n token-lab \
  -o jsonpath='{.automountServiceAccountToken}')
[ "$automount" = "false" ] || fail "automountServiceAccountToken is not false"

# No long-lived token Secret should exist for the account.
secrets=$(kubectl get secrets -n token-lab \
  --field-selector type=kubernetes.io/service-account-token \
  -o jsonpath='{.items[*].metadata.name}')
[ -z "$secrets" ] || fail "unexpected long-lived SA token secret: $secrets"

audience=$(kubectl get deployment api-client -n token-lab -o jsonpath=\
'{.spec.template.spec.volumes[0].projected.sources[0].serviceAccountToken.audience}')
[ "$audience" = "payments-api" ] || fail "unexpected audience: $audience"

kubectl port-forward -n token-lab svc/api-client 18080:80 >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
for _ in $(seq 1 20); do
  curl -sf localhost:18080/healthz >/dev/null && break
  sleep 0.5
done

report=$(curl -sf localhost:18080/token)
echo "$report"
echo "$report" | grep -q '"audience": "payments-api"' \
  || fail "token audience is not payments-api"
echo "$report" | grep -q 'system:serviceaccount:token-lab:api-client' \
  || fail "unexpected token subject"

echo "All checks passed."
