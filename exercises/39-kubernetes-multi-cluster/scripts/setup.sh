#!/usr/bin/env bash
# Create two kind clusters (lab-eu, lab-us) and deploy the same demo
# app to both. Run from the exercise root.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"

echo "== Building demo image =="
docker build -t multi-demo:39 "$ROOT/app"

for cluster in eu us; do
  echo "== Creating kind cluster lab-$cluster =="
  if kind get clusters | grep -qx "lab-$cluster"; then
    echo "lab-$cluster already exists, reusing it."
  else
    kind create cluster --config "$ROOT/manifests/kind-config-$cluster.yaml"
  fi

  echo "== Loading image into lab-$cluster =="
  kind load docker-image multi-demo:39 --name "lab-$cluster"

  echo "== Deploying to lab-$cluster =="
  kubectl --context "kind-lab-$cluster" apply -f "$ROOT/manifests/00-namespace.yaml"
  kubectl --context "kind-lab-$cluster" apply -f "$ROOT/manifests/01-deployment.yaml"
  kubectl --context "kind-lab-$cluster" apply -f "$ROOT/manifests/02-service.yaml"

  # Tell the app which cluster it runs in, so the two clusters
  # are distinguishable from the outside.
  if [ "$cluster" = "eu" ]; then
    kubectl --context "kind-lab-$cluster" -n multi-demo \
      set env deployment/demo CLUSTER_NAME=eu-central
  else
    kubectl --context "kind-lab-$cluster" -n multi-demo \
      set env deployment/demo CLUSTER_NAME=us-east
  fi

  kubectl --context "kind-lab-$cluster" -n multi-demo \
    rollout status deployment/demo --timeout=120s
done

echo
echo "Done. Both clusters are serving:"
echo "  lab-eu: http://localhost:8080  (cluster eu-central)"
echo "  lab-us: http://localhost:8081  (cluster us-east)"
echo "Run ./scripts/test.sh to verify, ./scripts/failover.sh to test failover."
