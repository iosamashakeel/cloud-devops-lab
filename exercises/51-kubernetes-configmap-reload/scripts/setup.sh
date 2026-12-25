#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if ! kind get clusters | grep -qx config-lab; then
  kind create cluster --name config-lab --config manifests/kind-config.yaml
fi

docker build -t config-lab-app:latest app/
kind load docker-image config-lab-app:latest --name config-lab

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-configmap.yaml
kubectl apply -f manifests/02-deployment.yaml
kubectl apply -f manifests/03-service.yaml
kubectl rollout status deployment/config-app -n config-lab --timeout=120s

echo
echo "Try it:"
echo "  kubectl port-forward -n config-lab svc/config-app 8080:80"
echo "  curl -s localhost:8080/config"
echo "  ./scripts/update-config.sh hello-v2 2"
