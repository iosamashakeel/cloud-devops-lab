#!/usr/bin/env bash
# Create the lab-multitenant kind cluster, install Calico (policy-only
# mode, so NetworkPolicy is actually enforced), build the demo image
# and deploy both tenants.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! kind get clusters 2>/dev/null | grep -qx "lab-multitenant"; then
  kind create cluster --name lab-multitenant
fi

# Calico in policy-only mode: kind's CNI keeps doing the networking,
# Calico only enforces NetworkPolicy.
kubectl apply -f https://raw.githubusercontent.com/projectcalico/calico/v3.28.0/manifests/calico.yaml
kubectl wait --for=condition=Available -n kube-system deployment/calico-kube-controllers --timeout=120s

docker build -t multi-tenant-demo:latest app/
kind load docker-image multi-tenant-demo:latest --name lab-multitenant

kubectl apply -f manifests/
kubectl wait --for=condition=Available -n team-a deployment/demo-a --timeout=120s
kubectl wait --for=condition=Available -n team-b deployment/demo-b --timeout=120s

echo "Done. Team A: kubectl get pods -n team-a | Team B: kubectl get pods -n team-b"
