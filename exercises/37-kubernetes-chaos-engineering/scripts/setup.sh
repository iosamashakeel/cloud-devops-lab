#!/usr/bin/env bash
# Set up the chaos-engineering lab: kind cluster, demo image,
# metrics-server (so kubectl top works), Chaos Mesh via Helm, and the
# demo app with its PodDisruptionBudget. The experiment manifests
# (04-06) are NOT applied here; the README applies them one at a time.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"
CHAOS_MESH_VERSION="2.7.2"

if ! kind get clusters | grep -qx "lab-chaos"; then
  echo "==> Creating kind cluster ..."
  kind create cluster --config "$MANIFESTS/kind-config.yaml"
else
  echo "==> kind cluster lab-chaos already exists."
fi

echo "==> Building demo image ..."
docker build -t lab-demo:37 "$SCRIPT_DIR/../app"

echo "==> Loading image into the kind cluster ..."
kind load docker-image lab-demo:37 --name lab-chaos

echo "==> Installing metrics-server (needed for kubectl top) ..."
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml >/dev/null
# kind's kubelet uses a self-signed cert; metrics-server needs to skip TLS verify.
kubectl patch deployment metrics-server -n kube-system \
  --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' >/dev/null 2>&1 || true
kubectl wait --namespace kube-system \
  --for=condition=available deployment/metrics-server \
  --timeout=180s

echo "==> Installing Chaos Mesh (v${CHAOS_MESH_VERSION}) ..."
if ! command -v helm >/dev/null 2>&1; then
  echo "ERROR: helm is required to install Chaos Mesh." >&2
  echo "Install it from https://helm.sh/docs/intro/install/ and re-run this script." >&2
  exit 1
fi
helm repo add chaos-mesh https://charts.chaos-mesh.org >/dev/null 2>&1 || true
helm repo update >/dev/null 2>&1 || true
helm upgrade --install chaos-mesh chaos-mesh/chaos-mesh \
  --namespace chaos-mesh --create-namespace \
  --version "$CHAOS_MESH_VERSION" \
  -f "$MANIFESTS/07-chaosmesh-values.yaml" >/dev/null
kubectl wait --namespace chaos-mesh \
  --for=condition=available deployment/chaos-controller-manager \
  --timeout=300s
kubectl wait --namespace chaos-mesh \
  --for=condition=available deployment/chaos-dashboard \
  --timeout=300s

echo "==> Applying the lab manifests ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"
kubectl apply -f "$MANIFESTS/01-deployment.yaml"
kubectl apply -f "$MANIFESTS/02-service.yaml"
kubectl apply -f "$MANIFESTS/03-poddisruptionbudget.yaml"

echo "==> Waiting for the demo app ..."
kubectl wait --namespace chaos-demo \
  --for=condition=available deployment/demo \
  --timeout=180s

echo
echo "==> Done. The demo is up and no experiment is running yet:"
echo "    kubectl get pods -n chaos-demo"
echo "    kubectl port-forward svc/demo -n chaos-demo 8080:8080"
echo "    curl http://localhost:8080/state"
echo
echo "    Start with the pod kill (README step 3):"
echo "    kubectl apply -f manifests/04-podchaos-kill.yaml"
echo
echo "    Chaos Mesh dashboard:"
echo "    kubectl port-forward svc/chaos-dashboard -n chaos-mesh 2333:2333"
