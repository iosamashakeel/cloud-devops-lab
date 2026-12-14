#!/usr/bin/env bash
# Verify the cluster-upgrades lab: cluster reachable, app healthy,
# PDB in place, replicas spread across nodes, and a drain of one
# worker that respects the PDB (app never drops below 2 available).
set -uo pipefail

FAIL=0
check() {
  if [ "$1" -eq 0 ]; then echo "ok - $2"; else echo "FAIL - $2"; FAIL=1; fi
}

kubectl cluster-info >/dev/null 2>&1
check $? "cluster is reachable"

kubectl wait --for=condition=Available -n upgrade-lab deployment/demo --timeout=60s >/dev/null 2>&1
check $? "demo deployment is available"

AVAILABLE=$(kubectl get deployment demo -n upgrade-lab -o jsonpath='{.status.availableReplicas}' 2>/dev/null)
[ "${AVAILABLE:-0}" -ge 2 ]
check $? "at least 2 demo replicas available (got ${AVAILABLE:-0})"

kubectl get pdb demo-pdb -n upgrade-lab >/dev/null 2>&1
check $? "PodDisruptionBudget demo-pdb exists"
[ "$(kubectl get pdb demo-pdb -n upgrade-lab -o jsonpath='{.spec.minAvailable}' 2>/dev/null)" = "2" ]
check $? "PDB minAvailable is 2"

# Replicas should be spread over more than one node (anti-affinity).
NODES=$(kubectl get pods -n upgrade-lab -o jsonpath='{.items[*].spec.nodeName}' 2>/dev/null | tr ' ' '\n' | sort -u | wc -l)
[ "$NODES" -ge 2 ]
check $? "replicas spread across at least 2 nodes (on $NODES)"

# The app answers through its Service.
kubectl exec -n upgrade-lab deploy/demo -- curl -s -m 5 http://demo.upgrade-lab.svc.cluster.local:8080/healthz >/dev/null 2>&1
check $? "demo answers through its Service"

# Drain a worker and confirm the PDB holds: the app must stay at
# >= 2 available replicas, then the node comes back.
WORKER=$(kubectl get nodes --no-headers -o custom-columns=NAME:.metadata.name | grep -v control-plane | head -1)
if [ -n "$WORKER" ]; then
  kubectl cordon "$WORKER" >/dev/null 2>&1
  kubectl drain "$WORKER" --ignore-daemonsets --delete-emptydir-data --timeout=90s >/dev/null 2>&1
  DRAIN_OK=$?
  AVAILABLE_AFTER=$(kubectl get deployment demo -n upgrade-lab -o jsonpath='{.status.availableReplicas}' 2>/dev/null)
  kubectl uncordon "$WORKER" >/dev/null 2>&1
  [ "$DRAIN_OK" -eq 0 ]
  check $? "drain of $WORKER completes within timeout"
  [ "${AVAILABLE_AFTER:-0}" -ge 2 ]
  check $? "app stayed at >= 2 available replicas during the drain (got ${AVAILABLE_AFTER:-0})"
else
  echo "FAIL - no worker node found to drain"
  FAIL=1
fi

[ "$FAIL" -eq 0 ] && echo "All checks passed." || { echo "Some checks failed."; exit 1; }
