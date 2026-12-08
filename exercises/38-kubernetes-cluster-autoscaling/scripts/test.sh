#!/usr/bin/env bash
# Checks for the cluster-autoscaling lab. Verifies the Deployment is
# available, the HPA exists with the right bounds, the PDB is in place,
# the Karpenter manifests parse and contain a NodePool with
# consolidation enabled, and that a spike produced at least one
# Pending pod (run ./scripts/scale-test.sh first — the Pending state
# is the trigger a real autoscaler would have acted on).
set -uo pipefail

PASS=0
FAIL=0

ok()   { echo "  PASS: $1"; PASS=$((PASS + 1)); }
bad()  { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

echo "==> Checking the cluster-autoscaling lab ..."
echo

# 1. The Deployment is available.
if kubectl get deployment demo-spiky -n autoscale-demo >/dev/null 2>&1; then
  AVAILABLE=$(kubectl get deployment demo-spiky -n autoscale-demo \
    -o jsonpath='{.status.availableReplicas}')
  if [[ "${AVAILABLE:-0}" -ge 1 ]]; then
    ok "demo-spiky Deployment is available ($AVAILABLE replica(s))"
  else
    bad "demo-spiky Deployment exists but has no available replicas"
  fi
else
  bad "demo-spiky Deployment not found (run ./scripts/setup.sh)"
fi

# 2. The HPA exists with the expected bounds (2 to 12 replicas).
if kubectl get hpa demo-spiky -n autoscale-demo >/dev/null 2>&1; then
  MIN=$(kubectl get hpa demo-spiky -n autoscale-demo \
    -o jsonpath='{.spec.minReplicas}')
  MAX=$(kubectl get hpa demo-spiky -n autoscale-demo \
    -o jsonpath='{.spec.maxReplicas}')
  if [[ "$MIN" == "2" && "$MAX" == "12" ]]; then
    ok "HPA demo-spiky scales 2 to 12 replicas"
  else
    bad "HPA demo-spiky has unexpected bounds (min=$MIN max=$MAX, want 2..12)"
  fi
else
  bad "HPA demo-spiky not found"
fi

# 3. The PodDisruptionBudget is in place.
if kubectl get pdb demo-spiky -n autoscale-demo >/dev/null 2>&1; then
  MIN_AVAIL=$(kubectl get pdb demo-spiky -n autoscale-demo \
    -o jsonpath='{.spec.minAvailable}')
  if [[ "$MIN_AVAIL" == "1" ]]; then
    ok "PDB demo-spiky keeps at least 1 replica available"
  else
    bad "PDB demo-spiky minAvailable is $MIN_AVAIL (want 1)"
  fi
else
  bad "PDB demo-spiky not found"
fi

# 4. The Karpenter NodePool manifest parses and enables consolidation.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODEPOOL="$SCRIPT_DIR/../manifests/04-karpenter-nodepool.yaml"
if python3 -c "import yaml,sys; list(yaml.safe_load_all(open('$NODEPOOL')))" 2>/dev/null; then
  if grep -q "kind: NodePool" "$NODEPOOL" \
     && grep -q "consolidationPolicy: WhenEmptyOrUnderutilized" "$NODEPOOL" \
     && grep -q "karpenter.sh/capacity-type" "$NODEPOOL"; then
    ok "Karpenter NodePool parses, consolidation on, spot capacity preferred"
  else
    bad "Karpenter NodePool is missing the NodePool kind, consolidation, or capacity-type"
  fi
else
  bad "Karpenter NodePool manifest does not parse as YAML"
fi

# 5. The Cluster Autoscaler values file exists and names a cluster.
VALUES="$SCRIPT_DIR/../manifests/06-cluster-autoscaler-values.yaml"
if python3 -c "import yaml; yaml.safe_load(open('$VALUES'))" 2>/dev/null \
   && grep -q "clusterName:" "$VALUES" \
   && grep -q "scale-down-unneeded-time:" "$VALUES"; then
  ok "Cluster Autoscaler values parse and set scale-down timers"
else
  bad "Cluster Autoscaler values file is missing or does not parse"
fi

# 6. At least one pod went Pending during the spike (the autoscaler trigger).
PENDING_EVENTS=$(kubectl get events -n autoscale-demo \
  --field-selector reason=FailedScheduling -o name 2>/dev/null | wc -l)
PENDING_NOW=$(kubectl get pods -n autoscale-demo \
  --field-selector=status.phase=Pending -o name 2>/dev/null | wc -l)
if [[ "$PENDING_EVENTS" -gt 0 || "$PENDING_NOW" -gt 0 ]]; then
  ok "Spike produced Pending pod(s) (FailedScheduling events: $PENDING_EVENTS, currently Pending: $PENDING_NOW)"
else
  bad "No Pending pods or FailedScheduling events — run ./scripts/scale-test.sh first"
fi

echo
echo "==> $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
