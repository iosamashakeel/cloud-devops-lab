#!/usr/bin/env bash
# Drive a canary release: switch the Rollout image to v2, then watch the
# canary steps (25% -> 50% -> 100%) complete and the stable Service serve v2.
# No kubectl plugin needed: plain kubectl patch + status polling.
set -euo pipefail

NS="rollout-demo"

echo "==> Current state:"
kubectl get rollout demo -n "$NS"

echo
echo "==> Triggering the canary release (image v1 -> v2) ..."
kubectl patch rollout demo -n "$NS" --type='json' \
  -p='[{"op":"replace","path":"/spec/template/spec/containers/0/image","value":"lab-demo:33-v2"},
       {"op":"replace","path":"/spec/template/spec/containers/0/env/0/value","value":"v2"}]'

echo "==> Waiting for the canary to start (canary pods appear) ..."
for _ in $(seq 1 60); do
  PHASE=$(kubectl get rollout demo -n "$NS" -o jsonpath='{.status.phase}')
  if [ "$PHASE" = "Progressing" ] || [ "$PHASE" = "Healthy" ]; then
    break
  fi
  sleep 5
done

echo "==> Canary in progress; waiting for full promotion ..."
kubectl wait --namespace "$NS" \
  --for=jsonpath='{.status.phase}'=Healthy rollout/demo \
  --timeout=600s

echo
echo "==> Rollout finished:"
kubectl get rollout demo -n "$NS"

echo
echo "==> Checking the stable Service now serves v2 ..."
kubectl port-forward -n "$NS" svc/demo-stable 18080:8080 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill $PF_PID 2>/dev/null || true' EXIT
sleep 3
BODY=$(curl -s http://localhost:18080/)
echo "stable Service response: $BODY"
echo "$BODY" | grep -q '"version": *"v2"' \
  || { echo "FAIL: stable Service is not serving v2"; exit 1; }

echo
echo "==> PASS: canary release completed, stable Service serves v2."
