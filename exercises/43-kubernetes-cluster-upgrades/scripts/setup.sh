#!/usr/bin/env bash
# Create the lab-upgrades kind cluster (1 control-plane + 2 workers),
# build the demo image and deploy the app with its PodDisruptionBudget.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! kind get clusters 2>/dev/null | grep -qx "lab-upgrades"; then
  kind create cluster --name lab-upgrades --config manifests/kind-config.yaml
fi

docker build -t cluster-upgrades-demo:latest app/
kind load docker-image cluster-upgrades-demo:latest --name lab-upgrades

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-deployment.yaml
kubectl apply -f manifests/02-poddisruptionbudget.yaml
kubectl apply -f manifests/03-service.yaml

kubectl wait --for=condition=Available -n upgrade-lab deployment/demo --timeout=120s

echo "Done. Pods: kubectl get pods -n upgrade-lab -o wide | PDB: kubectl get pdb -n upgrade-lab"
