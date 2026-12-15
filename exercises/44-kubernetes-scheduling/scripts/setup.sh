#!/usr/bin/env bash
# Create the lab-scheduling kind cluster (1 control-plane + 2
# workers), turn the workers into a general pool and a tainted
# batch pool, build the demo image and deploy the three workloads.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! kind get clusters 2>/dev/null | grep -qx "lab-scheduling"; then
  kind create cluster --name lab-scheduling --config manifests/kind-config.yaml
fi

# Pool setup. The label says what a node is for; the taint keeps
# everything except tolerating pods off the batch node. Labels and
# taints are applied before the Deployments so the first pods
# already schedule under the final rules.
kubectl label node lab-scheduling-worker lab-pool=general --overwrite
kubectl label node lab-scheduling-worker2 lab-pool=batch --overwrite
kubectl taint node lab-scheduling-worker2 dedicated=batch:NoSchedule --overwrite

docker build -t scheduling-demo:latest app/
kind load docker-image scheduling-demo:latest --name lab-scheduling

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-deployment-web.yaml
kubectl apply -f manifests/02-deployment-batch.yaml
kubectl apply -f manifests/03-deployment-cache.yaml
kubectl apply -f manifests/04-service.yaml

kubectl wait --for=condition=Available -n scheduling-lab \
  deployment/web deployment/batch deployment/cache --timeout=120s

echo "Done. Placement: kubectl get pods -n scheduling-lab -o wide"
