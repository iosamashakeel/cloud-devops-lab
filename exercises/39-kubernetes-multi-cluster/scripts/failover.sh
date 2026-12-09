#!/usr/bin/env bash
# Failover test: stop the app in lab-eu, prove lab-us keeps serving,
# then bring lab-eu back. Run from the exercise root.
set -euo pipefail

echo "== Scaling demo to 0 in lab-eu =="
kubectl --context kind-lab-eu -n multi-demo scale deployment/demo --replicas=0
kubectl --context kind-lab-eu -n multi-demo rollout status deployment/demo --timeout=60s
sleep 2

echo "== lab-eu should now be down =="
if curl -fsS --max-time 3 http://localhost:8080/ >/dev/null 2>&1; then
  echo "UNEXPECTED: lab-eu still answers (old pods may still be terminating)."
else
  echo "OK: lab-eu does not answer."
fi

echo "== lab-us should still serve =="
curl -fsS http://localhost:8081/ | python3 -m json.tool
echo "OK: lab-us kept serving through the outage."

echo "== Restoring lab-eu =="
kubectl --context kind-lab-eu -n multi-demo scale deployment/demo --replicas=2
kubectl --context kind-lab-eu -n multi-demo rollout status deployment/demo --timeout=120s
curl -fsS http://localhost:8080/healthz >/dev/null
echo "OK: lab-eu is back. Both clusters healthy."
