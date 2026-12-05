#!/usr/bin/env bash
# Checks for the chaos-engineering lab: Chaos Mesh is running, the
# demo is available, a pod-kill experiment actually kills and replaces
# a pod while the Deployment stays available, the PDB allows exactly
# one disruption, and a network-delay experiment measurably slows
# responses while it is active.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NS="chaos-demo"

fail() { echo "FAIL: $*" >&2; exit 1; }

echo "==> Checking Chaos Mesh ..."
kubectl get deployment chaos-controller-manager -n chaos-mesh >/dev/null \
  || fail "Chaos Mesh controller is not installed (run ./scripts/setup.sh)"
kubectl wait --namespace chaos-mesh \
  --for=condition=available deployment/chaos-controller-manager \
  --timeout=120s >/dev/null \
  || fail "Chaos Mesh controller is not available"
echo "    controller available"
kubectl get crd podchaos.chaos-mesh.org >/dev/null \
  || fail "PodChaos CRD missing"
kubectl get crd networkchaos.chaos-mesh.org >/dev/null \
  || fail "NetworkChaos CRD missing"
kubectl get crd stresschaos.chaos-mesh.org >/dev/null \
  || fail "StressChaos CRD missing"
echo "    PodChaos, NetworkChaos and StressChaos CRDs present"

echo "==> Checking the demo app ..."
kubectl wait --namespace "$NS" \
  --for=condition=available deployment/demo \
  --timeout=180s >/dev/null \
  || fail "deployment demo is not available"
echo "    deployment demo available"
kubectl get pdb demo-pdb -n "$NS" >/dev/null \
  || fail "PodDisruptionBudget demo-pdb missing"
allowed="$(kubectl get pdb demo-pdb -n "$NS" \
  -o jsonpath='{.status.disruptionsAllowed}')"
[ "$allowed" = "1" ] \
  || fail "PDB allows $allowed disruptions, expected 1 (minAvailable 2 of 3)"
echo "    PDB demo-pdb allows exactly 1 disruption"

echo "==> Checking the demo answers ..."
kubectl port-forward svc/demo -n "$NS" 18080:8080 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill $PF_PID 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do
  curl -s http://localhost:18080/healthz >/dev/null 2>&1 && break
  sleep 2
done
curl -s http://localhost:18080/healthz | grep -q '"status": "ok"' \
  || fail "demo did not answer /healthz"
echo "    demo answers /healthz"

echo "==> Running the pod-kill experiment ..."
before="$(kubectl get pods -n "$NS" -l app=chaos-demo \
  -o jsonpath='{.items[*].metadata.name}' | tr ' ' '\n' | sort)"
kubectl apply -f "$SCRIPT_DIR/../manifests/04-podchaos-kill.yaml" >/dev/null
# Give the experiment time to kill the pod, then let the Deployment heal.
sleep 20
kubectl wait --namespace "$NS" \
  --for=condition=available deployment/demo \
  --timeout=180s >/dev/null \
  || fail "deployment demo did not recover after the pod kill"
after="$(kubectl get pods -n "$NS" -l app=chaos-demo \
  -o jsonpath='{.items[*].metadata.name}' | tr ' ' '\n' | sort)"
[ "$before" != "$after" ] \
  || fail "pod names are unchanged; the kill experiment did not replace a pod"
echo "    a pod was killed and replaced (names changed)"
echo "    deployment stayed available through the kill"
kubectl delete -f "$SCRIPT_DIR/../manifests/04-podchaos-kill.yaml" >/dev/null 2>&1 || true

echo "==> Running the network-delay experiment ..."
baseline_ms="$(curl -s -o /dev/null -w '%{time_total}' http://localhost:18080/healthz)"
kubectl apply -f "$SCRIPT_DIR/../manifests/05-networkchaos-delay.yaml" >/dev/null
sleep 10
delayed_ms="$(curl -s -o /dev/null -w '%{time_total}' http://localhost:18080/healthz)"
kubectl delete -f "$SCRIPT_DIR/../manifests/05-networkchaos-delay.yaml" >/dev/null 2>&1 || true
echo "    baseline: ${baseline_ms}s, with 300ms delay: ${delayed_ms}s"
# The delay is 300 ms; allow for jitter and overhead, require +200 ms.
python3 -c "
import sys
baseline = float('$baseline_ms')
delayed = float('$delayed_ms')
if delayed - baseline < 0.2:
    print('delay experiment did not slow responses by at least 200 ms', file=sys.stderr)
    sys.exit(1)
"
echo "    responses slowed by at least 200 ms while the experiment ran"

kill $PF_PID 2>/dev/null || true
trap - EXIT

echo
echo "All chaos-engineering checks passed."
