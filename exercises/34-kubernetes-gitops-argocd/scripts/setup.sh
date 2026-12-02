#!/usr/bin/env bash
# Set up the GitOps lab: kind cluster, Argo CD, demo app managed from git.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"

ARGOCD_VERSION="v2.13.3"

if ! kind get clusters | grep -qx "lab-gitops"; then
  echo "==> Creating kind cluster ..."
  kind create cluster --config "$MANIFESTS/kind-config.yaml"
else
  echo "==> kind cluster lab-gitops already exists."
fi

echo "==> Building demo image ..."
docker build -t lab-demo:34 "$SCRIPT_DIR/../app"

echo "==> Loading image into the kind cluster ..."
kind load docker-image lab-demo:34 --name lab-gitops

echo "==> Applying lab namespaces ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"

echo "==> Installing Argo CD ($ARGOCD_VERSION) ..."
kubectl apply -n argocd -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"

echo "==> Waiting for Argo CD server to become ready ..."
kubectl wait --namespace argocd \
  --for=condition=available deployment/argocd-server \
  --timeout=600s

echo "==> Applying AppProject and Application ..."
kubectl apply -f "$MANIFESTS/01-appproject.yaml"
kubectl apply -f "$MANIFESTS/02-application.yaml"

echo "==> Waiting for the Application to sync and become healthy ..."
for _ in $(seq 1 30); do
  sync="$(kubectl get application gitops-demo -n argocd -o jsonpath='{.status.sync.status}' 2>/dev/null || echo "")"
  health="$(kubectl get application gitops-demo -n argocd -o jsonpath='{.status.health.status}' 2>/dev/null || echo "")"
  echo "    sync=$sync health=$health"
  if [ "$sync" = "Synced" ] && [ "$health" = "Healthy" ]; then
    break
  fi
  sleep 10
done

echo "==> Waiting for the demo deployment ..."
kubectl wait --namespace gitops-demo \
  --for=condition=available deployment/demo \
  --timeout=300s

echo
echo "==> Done. The demo app is now managed by Argo CD from git."
echo
echo "    Argo CD UI:"
echo "      kubectl port-forward svc/argocd-server -n argocd 8080:443"
echo "      open https://localhost:8080  (admin / initial password below)"
echo
echo "      kubectl -n argocd get secret argocd-initial-admin-secret \\"
echo "        -o jsonpath='{.data.password}' | base64 -d; echo"
echo
echo "    Demo app:"
echo "      kubectl port-forward svc/demo -n gitops-demo 8081:8080"
echo "      curl http://localhost:8081/"
