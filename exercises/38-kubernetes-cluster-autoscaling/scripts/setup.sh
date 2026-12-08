#!/usr/bin/env bash
# Set up the cluster-autoscaling lab: kind cluster with ONE worker
# node (deliberately small, so a spike runs out of room), demo image,
# metrics-server (so kubectl top and the HPA work), and the bursty app.
#
# The Karpenter and Cluster Autoscaler manifests in this exercise are
# for a real EKS cluster and are NOT applied here — kind has no cloud
# API for them to call. The lab demonstrates the trigger side: pods
# going Pending, and what a node scale-out looks like.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"

if ! kind get clusters | grep -qx "lab-autoscale"; then
  echo "==> Creating kind cluster (1 worker, on purpose) ..."
  kind create cluster --config "$MANIFESTS/kind-config.yaml"
else
  echo "==> kind cluster lab-autoscale already exists."
fi

echo "==> Building demo image ..."
docker build -t lab-demo:38 "$SCRIPT_DIR/../app"

echo "==> Loading image into the kind cluster ..."
kind load docker-image lab-demo:38 --name lab-autoscale

echo "==> Installing metrics-server (needed for kubectl top and the HPA) ..."
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml >/dev/null
# kind's kubelet uses a self-signed cert; metrics-server needs to skip TLS verify.
kubectl patch deployment metrics-server -n kube-system \
  --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' >/dev/null 2>&1 || true
kubectl wait --namespace kube-system \
  --for=condition=available deployment/metrics-server \
  --timeout=180s

echo "==> Applying the lab manifests ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"
kubectl apply -f "$MANIFESTS/01-deployment-spiky.yaml"
kubectl apply -f "$MANIFESTS/02-hpa.yaml"
kubectl apply -f "$MANIFESTS/03-poddisruptionbudget.yaml"

echo "==> Waiting for the demo app ..."
kubectl wait --namespace autoscale-demo \
  --for=condition=available deployment/demo-spiky \
  --timeout=180s

echo
echo "==> Done. The cluster has one worker node on purpose."
echo "    Generate a spike and watch pods go Pending:"
echo "    ./scripts/scale-test.sh"
echo
echo "    Then simulate a scale-out (rebuild with 2 workers):"
echo "    ./scripts/scale-test.sh --scale-out"
