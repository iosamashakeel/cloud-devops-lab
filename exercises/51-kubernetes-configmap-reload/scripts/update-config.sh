#!/usr/bin/env bash
# Patch the ConfigMap, then poll the app until the mounted
# file shows the new greeting. The env value will not move.
set -euo pipefail
cd "$(dirname "$0")/.."

greeting="${1:?usage: update-config.sh <greeting> <version>}"
version="${2:?usage: update-config.sh <greeting> <version>}"

kubectl patch configmap app-config -n config-lab --type merge -p "{
  \"data\": {
    \"greeting\": \"${greeting}\",
    \"config.json\": \"{\\\"greeting\\\": \\\"${greeting}\\\", \\\"version\\\": ${version}, \\\"feature_flag\\\": true}\"
  }
}"

echo "ConfigMap patched. Waiting for kubelet volume sync..."
for i in $(seq 1 30); do
  body=$(kubectl exec -n config-lab deploy/config-app -- \
    python -c "import urllib.request; print(urllib.request.urlopen('http://localhost:8080/config').read().decode())" \
    2>/dev/null || true)
  echo "  attempt ${i}: ${body}"
  if echo "${body}" | grep -q "\"greeting_from_file\": \"${greeting}\""; then
    echo "Mounted file updated. Note greeting_from_env is still stale."
    exit 0
  fi
  sleep 5
done

echo "File did not update within 150s." >&2
exit 1
