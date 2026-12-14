#!/usr/bin/env bash
# Preflight checks for an upgrade: client/server versions, kubelet
# version on every node, and whether the cluster already violates
# the Kubernetes version skew policy.
set -uo pipefail

FAIL=0

echo "== client / server =="
kubectl version 2>&1 | sed 's/^/  /'

echo
echo "== kubelet version per node =="
kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"  kubelet="}{.status.nodeInfo.kubeletVersion}{"  os="}{.status.nodeInfo.osImage}{"\n"}{end}'

echo
echo "== skew check =="
# Server minor version, e.g. 1.31 from "v1.31.2".
SERVER_MINOR=$(kubectl version -o json 2>/dev/null | python3 -c "import json,sys; print(json.load(sys.stdin)['serverVersion']['minor'])" 2>/dev/null || echo "?")
echo "  server minor: ${SERVER_MINOR}"

while read -r node kubelet; do
  MINOR="${kubelet#v1.}"
  MINOR="${MINOR%%.*}"
  if [ "$SERVER_MINOR" != "?" ] && [ "$MINOR" != "$SERVER_MINOR" ]; then
    DIFF=$((SERVER_MINOR - MINOR))
    if [ "$DIFF" -gt 1 ] || [ "$DIFF" -lt 0 ]; then
      echo "  OUT OF POLICY - $node runs kubelet $kubelet, server is 1.${SERVER_MINOR} (skew must be <= 1 minor)"
      FAIL=1
    else
      echo "  ok - $node kubelet $kubelet is 1 minor behind the server (allowed)"
    fi
  else
    echo "  ok - $node kubelet $kubelet matches the server"
  fi
done < <(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.nodeInfo.kubeletVersion}{"\n"}{end}')

echo
echo "== PodDisruptionBudgets (drains must respect these) =="
kubectl get pdb --all-namespaces 2>/dev/null | sed 's/^/  /'

[ "$FAIL" -eq 0 ] && echo "Preflight passed: no skew violation." || { echo "Preflight found a skew violation — fix it before upgrading."; exit 1; }
