#!/usr/bin/env bash
# Set up the progressive delivery lab: kind cluster, Argo Rollouts,
# demo app v1, canary + stable Services, smoke-test AnalysisTemplate.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"

ROLLOUTS_VERSION="v1.8.2"

if ! kind get clusters | grep -qx "lab-rollout"; then
  echo "==> Creating kind cluster ..."
  kind create cluster --config "$MANIFESTS/kind-config.yaml"
else
  echo "==> kind cluster lab-rollout already exists."
fi

echo "==> Building demo images (v1 and v2) ..."
docker build --build-arg APP_VERSION=v1 -t lab-demo:33-v1 "$SCRIPT_DIR/../app"
docker build --build-arg APP_VERSION=v2 -t lab-demo:33-v2 "$SCRIPT_DIR/../app"

echo "==> Loading images into the kind cluster ..."
kind load docker-image lab-demo:33-v1 --name lab-rollout
kind load docker-image lab-demo:33-v2 --name lab-rollout

echo "==> Installing Argo Rollouts ($ROLLOUTS_VERSION) ..."
kubectl apply -f "https://github.com/argoproj/argo-rollouts/releases/download/${ROLLOUTS_VERSION}/install.yaml"

echo "==> Waiting for the Argo Rollouts controller ..."
kubectl wait --namespace argo-rollouts \
  --for=condition=available deployment/argo-rollouts \
  --timeout=300s

echo "==> Applying lab manifests ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"
kubectl apply -f "$MANIFESTS/03-analysis-template.yaml"
kubectl apply -f "$MANIFESTS/02-services.yaml"
kubectl apply -f "$MANIFESTS/01-rollout.yaml"

echo "==> Waiting for the Rollout to become healthy ..."
kubectl wait --namespace rollout-demo \
  --for=jsonpath='{.status.phase}'=Healthy rollout/demo \
  --timeout=300s

echo
echo "==> Done. v1 is live on the stable Service:"
echo "    kubectl port-forward -n rollout-demo svc/demo-stable 8080:8080"
echo "    curl http://localhost:8080/   # -> version v1"
echo
echo "    Start a canary release with:  ./scripts/test.sh"
