#!/usr/bin/env bash
# Set up the cost-optimization lab: kind cluster, demo image, metrics-server
# (so kubectl top and the HPA work), the Vertical Pod Autoscaler, both
# versions of the demo app, and Kubecost if helm is available.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"
VPA_VERSION="1.0.0"
VPA_BASE="https://raw.githubusercontent.com/kubernetes/autoscaler/vertical-pod-autoscaler-${VPA_VERSION}/vertical-pod-autoscaler/deploy"

if ! kind get clusters | grep -qx "lab-cost"; then
  echo "==> Creating kind cluster ..."
  kind create cluster --config "$MANIFESTS/kind-config.yaml"
else
  echo "==> kind cluster lab-cost already exists."
fi

echo "==> Building demo image ..."
docker build -t lab-demo:36 "$SCRIPT_DIR/../app"

echo "==> Loading image into the kind cluster ..."
kind load docker-image lab-demo:36 --name lab-cost

echo "==> Installing metrics-server (needed for kubectl top and the HPA) ..."
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml >/dev/null
# kind's kubelet uses a self-signed cert; metrics-server needs to skip TLS verify.
kubectl patch deployment metrics-server -n kube-system \
  --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' >/dev/null 2>&1 || true
kubectl wait --namespace kube-system \
  --for=condition=available deployment/metrics-server \
  --timeout=180s

echo "==> Installing the Vertical Pod Autoscaler (v${VPA_VERSION}) ..."
kubectl apply -f "$VPA_BASE/vpa-v1-crd.yaml" >/dev/null
kubectl apply -f "$VPA_BASE/vpa-rbac.yaml" >/dev/null
kubectl apply -f "$VPA_BASE/admission-controller-deployment.yaml" >/dev/null
kubectl apply -f "$VPA_BASE/recommender-deployment.yaml" >/dev/null
kubectl apply -f "$VPA_BASE/updater-deployment.yaml" >/dev/null

echo "==> Applying the lab manifests ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"
kubectl apply -f "$MANIFESTS/01-limitrange.yaml"
kubectl apply -f "$MANIFESTS/02-resourcequota.yaml"
kubectl apply -f "$MANIFESTS/03-deployment-wasteful.yaml"
kubectl apply -f "$MANIFESTS/04-deployment-rightsized.yaml"
kubectl apply -f "$MANIFESTS/05-vpa.yaml"
kubectl apply -f "$MANIFESTS/06-hpa.yaml"

echo "==> Waiting for the demo apps ..."
kubectl wait --namespace cost-demo \
  --for=condition=available deployment/demo-wasteful \
  --timeout=180s
kubectl wait --namespace cost-demo \
  --for=condition=available deployment/demo-rightsized \
  --timeout=180s

if command -v helm >/dev/null 2>&1; then
  echo "==> Installing Kubecost (helm found) ..."
  helm repo add kubecost https://kubecost.github.io/cost-analyzer/ >/dev/null 2>&1 || true
  helm repo update >/dev/null 2>&1 || true
  helm upgrade --install kubecost kubecost/cost-analyzer \
    --namespace kubecost --create-namespace \
    -f "$MANIFESTS/07-kubecost-values.yaml" >/dev/null \
    || echo "    WARNING: Kubecost install failed (optional step) - see README step 7"
else
  echo "==> helm not found, skipping Kubecost (optional step 7 in the README)."
fi

echo
echo "==> Done. Compare the two Deployments:"
echo "    kubectl top pods -n cost-demo"
echo "    ./scripts/rightsize.sh"
echo
echo "    kubectl port-forward svc/demo-rightsized -n cost-demo 8080:8080"
echo "    curl \"http://localhost:8080/work?cpu_seconds=5&mb=64\""
echo
echo "    Kubecost UI: kubectl port-forward svc/kubecost-cost-analyzer -n kubecost 9090:9090"
