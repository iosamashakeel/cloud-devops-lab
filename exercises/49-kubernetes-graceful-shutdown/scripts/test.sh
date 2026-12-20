#!/usr/bin/env bash
# Assert the deployment is fully available, the PDB allows
# exactly one voluntary disruption, the grace period covers
# preStop + drain, and the app answers. Run after setup.sh.
# The drain itself is a manual README step; this script does
# not evict anything.
set -euo pipefail

fail() { echo "FAIL: $1" >&2; exit 1; }

kubectl wait --for=condition=Available -n graceful-lab \
  deployment/web --timeout=120s >/dev/null

ready="$(kubectl get deployment web -n graceful-lab \
  -o jsonpath='{.status.readyReplicas}')"
[ "$ready" = "3" ] || fail "readyReplicas is '$ready', want 3"
echo "ok: 3/3 replicas ready"

min_available="$(kubectl get pdb web -n graceful-lab \
  -o jsonpath='{.spec.minAvailable}')"
[ "$min_available" = "2" ] \
  || fail "pdb minAvailable is '$min_available', want 2"

allowed="$(kubectl get pdb web -n graceful-lab \
  -o jsonpath='{.status.disruptionsAllowed}')"
[ "$allowed" = "1" ] \
  || fail "disruptionsAllowed is '$allowed', want 1"
echo "ok: PDB minAvailable=2, one voluntary disruption allowed"

grace="$(kubectl get deployment web -n graceful-lab \
  -o jsonpath='{.spec.template.spec.terminationGracePeriodSeconds}')"
[ "$grace" = "30" ] \
  || fail "terminationGracePeriodSeconds is '$grace', want 30"
echo "ok: terminationGracePeriodSeconds=30 covers preStop 5s + drain 5s"

body="$(kubectl exec -n graceful-lab deploy/web -- python3 -c \
  "import urllib.request; print(urllib.request.urlopen('http://localhost:8080/').read().decode())")"
echo "$body" | grep -q "graceful-demo from" \
  || fail "unexpected app response: $body"
echo "ok: app answers: $body"

echo "All checks passed."
