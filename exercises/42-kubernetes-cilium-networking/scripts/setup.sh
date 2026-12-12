#!/usr/bin/env bash
# Sets up the Cilium lab: kind cluster without kube-proxy/default CNI,
# Cilium via Helm, then the demo frontend + backend.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXERCISE_DIR="$(dirname "$SCRIPT_DIR")"
CLUSTER=cilium-lab

for cmd in kind kubectl helm docker; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "missing required tool: $cmd" >&2; exit 1; }
done

kind create cluster --config "$EXERCISE_DIR/manifests/kind-config.yaml"

helm repo add cilium https://helm.cilium.io/ >/dev/null
helm repo update >/dev/null
helm install cilium cilium/cilium \
  --version 1.16.1 \
  --namespace kube-system \
  --values "$EXERCISE_DIR/manifests/cilium-values.yaml"

kubectl -n kube-system rollout status ds/cilium --timeout=300s
kubectl -n kube-system rollout status deploy/cilium-operator --timeout=180s

docker build -t cilium-demo:local "$EXERCISE_DIR/app"
kind load docker-image cilium-demo:local --name "$CLUSTER"

kubectl apply -f "$EXERCISE_DIR/manifests/00-namespace.yaml"
kubectl apply -f "$EXERCISE_DIR/manifests/01-backend-deployment.yaml"
kubectl apply -f "$EXERCISE_DIR/manifests/02-frontend-deployment.yaml"

kubectl -n cilium-lab rollout status deploy/backend --timeout=180s
kubectl -n cilium-lab rollout status deploy/frontend --timeout=180s

echo "Ready. Try: kubectl exec -n cilium-lab deploy/frontend -- curl -s http://backend:8080/api/hello"
