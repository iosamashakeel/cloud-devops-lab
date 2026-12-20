#!/usr/bin/env bash
# Create the graceful-lab kind cluster (1 control-plane +
# 2 workers, so a node can be drained), build the demo image,
# load it, and deploy.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! kind get clusters 2>/dev/null | grep -qx "graceful-lab"; then
  kind create cluster --name graceful-lab \
    --config manifests/kind-config.yaml
fi

docker build -t graceful-demo:1.0.0 app/
kind load docker-image graceful-demo:1.0.0 --name graceful-lab

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-deployment.yaml
kubectl apply -f manifests/02-service.yaml
kubectl apply -f manifests/03-poddisruptionbudget.yaml

kubectl wait --for=condition=Available -n graceful-lab \
  deployment/web --timeout=180s

echo "Done. Three replicas across two workers:"
echo "  kubectl get pods -n graceful-lab -o wide"
echo "  kubectl get pdb -n graceful-lab"
