#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if ! kind get clusters | grep -qx token-lab; then
  kind create cluster --name token-lab --config manifests/kind-config.yaml
fi

docker build -t token-lab-app:latest app/
kind load docker-image token-lab-app:latest --name token-lab

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-serviceaccount.yaml
kubectl apply -f manifests/02-deployment.yaml
kubectl apply -f manifests/03-service.yaml
kubectl rollout status deployment/api-client -n token-lab --timeout=120s

echo
echo "Try it:"
echo "  kubectl port-forward -n token-lab svc/api-client 8080:80"
echo "  curl -s localhost:8080/token"
