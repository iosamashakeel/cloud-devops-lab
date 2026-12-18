#!/usr/bin/env bash
# Create the sidecar-lab kind cluster, build the demo image,
# load it into kind and deploy the web app with its native
# log-shipper sidecar.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! kind get clusters 2>/dev/null | grep -qx "sidecar-lab"; then
  kind create cluster --name sidecar-lab --config manifests/kind-config.yaml
fi

docker build -t sidecar-demo:latest app/
kind load docker-image sidecar-demo:latest --name sidecar-lab

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-deployment.yaml
kubectl apply -f manifests/03-service.yaml

kubectl wait --for=condition=Available -n sidecar-lab \
  deployment/web --timeout=120s

echo "Done. Generate traffic and watch the shipper:"
echo "  kubectl exec -n sidecar-lab deploy/web -c web -- python3 -c \"import urllib.request; print(urllib.request.urlopen('http://localhost:8080/').read().decode())\""
echo "  kubectl logs -n sidecar-lab deploy/web -c log-shipper"
