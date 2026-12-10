#!/usr/bin/env bash
# Prove team-b's quota bites: scale past the cap, confirm the extra
# pods stay Pending, then scale back down.
set -uo pipefail

kubectl scale deploy/demo-b -n team-b --replicas=6
sleep 10

PENDING=$(kubectl get pods -n team-b --field-selector=status.phase=Pending --no-headers 2>/dev/null | wc -l)
echo "Pending pods in team-b: $PENDING"
kubectl describe quota team-b-quota -n team-b | grep -E "pods|requests.cpu"

if [ "$PENDING" -ge 1 ]; then
  echo "ok - quota blocked the extra replicas"
else
  echo "FAIL - all replicas scheduled, quota did not bite"
fi

kubectl scale deploy/demo-b -n team-b --replicas=2
kubectl wait --for=condition=Available -n team-b deployment/demo-b --timeout=60s
echo "Scaled back to 2 replicas."
