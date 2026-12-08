#!/usr/bin/env bash
# Generate a traffic spike against the demo app so the HPA scales the
# Deployment up — past what a single kind worker node can hold — and
# pods go Pending. That Pending state is the exact signal a cluster
# autoscaler reacts to on a real cluster.
#
# Usage:
#   ./scripts/scale-test.sh            # spike the app, report Pending pods
#   ./scripts/scale-test.sh --scale-out  # rebuild the cluster with 2
#                                        # workers and show the pending
#                                        # pods scheduling
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"

if [[ "${1:-}" == "--scale-out" ]]; then
  echo "==> Simulating a scale-out: rebuilding the cluster with 2 workers ..."
  echo "    (kind cannot add a node to a running cluster, so the rebuild"
  echo "     is the honest equivalent of what an autoscaler triggers.)"
  kind delete cluster --name lab-autoscale
  kind create cluster --config "$MANIFESTS/kind-config-2workers.yaml"
  echo "==> Reloading the demo image and redeploying ..."
  kind load docker-image lab-demo:38 --name lab-autoscale
  kubectl apply -f "$MANIFESTS/00-namespace.yaml"
  kubectl apply -f "$MANIFESTS/01-deployment-spiky.yaml"
  kubectl apply -f "$MANIFESTS/02-hpa.yaml"
  kubectl apply -f "$MANIFESTS/03-poddisruptionbudget.yaml"
  # Scale back up to the replica count the spike reached, so the
  # previously-pending pods can be seen scheduling.
  kubectl scale deployment demo-spiky -n autoscale-demo --replicas=8
  echo "==> Waiting for the pods to schedule on the new node ..."
  kubectl wait --namespace autoscale-demo \
    --for=condition=available deployment/demo-spiky \
    --timeout=180s
  echo
  kubectl get nodes
  kubectl get pods -n autoscale-demo -o wide
  echo
  echo "==> Scale-out complete: 8 replicas now fit across 2 workers."
  exit 0
fi

echo "==> Port-forwarding the demo app ..."
kubectl port-forward svc/demo-spiky -n autoscale-demo 8080:8080 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill $PF_PID 2>/dev/null || true' EXIT
sleep 3

echo "==> Hammering /work to drive CPU up (HPA target: 50% of 100m) ..."
for i in $(seq 1 40); do
  curl -s "http://localhost:8080/work?cpu_seconds=2&mb=16" >/dev/null &
  sleep 0.5
done
wait
sleep 5

echo
echo "==> HPA status:"
kubectl get hpa -n autoscale-demo
echo
echo "==> Pods (Pending = out of capacity, the autoscaler trigger):"
kubectl get pods -n autoscale-demo
echo

PENDING=$(kubectl get pods -n autoscale-demo --field-selector=status.phase=Pending -o name 2>/dev/null | wc -l)
if [[ "$PENDING" -gt 0 ]]; then
  echo "==> $PENDING pod(s) Pending. The scheduler's reason:"
  kubectl get events -n autoscale-demo --sort-by=.lastTimestamp \
    | grep -i "FailedScheduling" | tail -3 || true
  echo
  echo "    On a real cluster, Karpenter or the Cluster Autoscaler would"
  echo "    now provision a node. Here, simulate it with:"
  echo "    ./scripts/scale-test.sh --scale-out"
else
  echo "==> No pods Pending yet — the HPA may still be scaling up."
  echo "    Wait a minute and run this script again."
fi
