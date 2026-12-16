#!/usr/bin/env bash
# Create the debug-lab kind cluster, build the shell-less demo
# image, load it into kind and deploy the app.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! kind get clusters 2>/dev/null | grep -qx "debug-lab"; then
  kind create cluster --name debug-lab --config manifests/kind-config.yaml
fi

docker build -t debug-demo:latest app/
kind load docker-image debug-demo:latest --name debug-lab

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-deployment.yaml
kubectl apply -f manifests/02-service.yaml

kubectl wait --for=condition=Available -n debug-lab \
  deployment/web --timeout=120s

echo "Done. Try: kubectl exec -n debug-lab deploy/web -- sh  (it should fail)"
