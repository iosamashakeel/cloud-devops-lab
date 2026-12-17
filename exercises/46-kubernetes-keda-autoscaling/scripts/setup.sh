#!/usr/bin/env bash
# Create the kind cluster, install KEDA, build the worker
# image, and deploy Redis + worker + ScaledObject.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! kind get clusters | grep -qx keda-lab; then
  kind create cluster --config manifests/kind-config.yaml
fi

# KEDA via its Helm chart: operator, metrics adapter, and the
# ScaledObject CRDs. Idempotent so re-running setup is safe.
helm repo add kedacore https://kedacore.github.io/charts >/dev/null
helm repo update kedacore >/dev/null
helm upgrade --install keda kedacore/keda \
  --namespace keda --create-namespace --wait

docker build -t keda-worker:latest app/
kind load docker-image keda-worker:latest --name keda-lab

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-redis.yaml
kubectl apply -f manifests/02-worker.yaml
kubectl apply -f manifests/03-scaledobject.yaml

kubectl rollout status -n keda-lab deploy/redis --timeout=120s

echo
echo "Ready. The worker sits at 0 replicas until jobs arrive:"
echo "  ./scripts/enqueue.sh 25"
echo "  kubectl get pods -n keda-lab -w"
