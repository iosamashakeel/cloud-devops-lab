#!/usr/bin/env bash
# Drain one worker the safe way: cordon it, drain it while the PDB
# protects the app, verify the app never drops below two available
# replicas, then uncordon the node so the cluster is whole again.
set -euo pipefail

cd "$(dirname "$0")/.."

NODE="${1:-lab-upgrades-worker}"

echo "== cordon $NODE =="
kubectl cordon "$NODE"

echo "== drain $NODE (60s timeout, DaemonSets ignored) =="
kubectl drain "$NODE" --ignore-daemonsets --delete-emptydir-data --timeout=60s

echo "== check the app survived the drain =="
kubectl get pods -n upgrade-lab -o wide
AVAILABLE=$(kubectl get deployment demo -n upgrade-lab -o jsonpath='{.status.availableReplicas}')
echo "  available replicas: ${AVAILABLE} (PDB requires at least 2)"
if [ "${AVAILABLE:-0}" -lt 2 ]; then
  echo "  WARNING: app dropped below the PDB minimum during the drain."
fi

echo "== uncordon $NODE =="
kubectl uncordon "$NODE"

echo "Done. Node $NODE is schedulable again."
