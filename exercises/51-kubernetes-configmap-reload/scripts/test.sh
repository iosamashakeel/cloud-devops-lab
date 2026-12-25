#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

fetch() {
  kubectl exec -n config-lab deploy/config-app -- \
    python -c "import urllib.request; print(urllib.request.urlopen('http://localhost:8080/config').read().decode())"
}

kubectl rollout status deployment/config-app -n config-lab --timeout=120s

before=$(fetch)
echo "before: ${before}"
env_before=$(echo "${before}" | python3 -c "import json,sys; print(json.load(sys.stdin)['greeting_from_env'])")

# Unique value so the test is repeatable.
stamp="hello-$(date +%s)"
./scripts/update-config.sh "${stamp}" 99 >/dev/null

after=$(fetch)
echo "after patch: ${after}"
echo "${after}" | grep -q "\"greeting_from_file\": \"${stamp}\"" \
  || { echo "FAIL: mounted file did not update"; exit 1; }
echo "${after}" | grep -q "\"greeting_from_env\": \"${env_before}\"" \
  || { echo "FAIL: env value should still be stale (${env_before})"; exit 1; }
echo "OK: file updated live, env stayed stale"

kubectl rollout restart deployment/config-app -n config-lab >/dev/null
kubectl rollout status deployment/config-app -n config-lab --timeout=120s >/dev/null

restarted=$(fetch)
echo "after restart: ${restarted}"
echo "${restarted}" | grep -q "\"greeting_from_env\": \"${stamp}\"" \
  || { echo "FAIL: env value did not update after restart"; exit 1; }
echo "OK: env value updated after rollout restart"
echo "All checks passed."
