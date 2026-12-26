#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Critical pod must be Running: it only got there by
# preempting a filler, since the node had no room for it.
kubectl rollout status deployment/critical-app -n priority-lab --timeout=180s >/dev/null
echo "OK: critical-app is running"

priority=$(kubectl get pod -n priority-lab -l app=critical-app \
  -o jsonpath='{.items[0].spec.priority}')
[ "${priority}" = "100000" ] \
  || { echo "FAIL: critical pod priority is ${priority}, expected 100000"; exit 1; }
echo "OK: critical pod priority is 100000"

# The filler Deployment still wants 2 replicas, but only one
# fits alongside the critical pod, so exactly one filler pod
# should be Running and its replacement stuck Pending.
running=$(kubectl get pods -n priority-lab -l app=filler \
  --field-selector=status.phase=Running --no-headers | wc -l)
pending=$(kubectl get pods -n priority-lab -l app=filler \
  --field-selector=status.phase=Pending --no-headers | wc -l)
[ "${running}" -eq 1 ] \
  || { echo "FAIL: ${running} filler pods running, expected 1"; exit 1; }
[ "${pending}" -ge 1 ] \
  || { echo "FAIL: no filler pod pending, expected the preempted replacement"; exit 1; }
echo "OK: one filler running, replacement pending after preemption"

# The scheduler records why the victim died.
kubectl get events -n priority-lab \
  -o jsonpath='{.items[*].reason}' | grep -qw Preempted \
  || { echo "FAIL: no Preempted event found"; exit 1; }
echo "OK: Preempted event recorded"
echo "All checks passed."
