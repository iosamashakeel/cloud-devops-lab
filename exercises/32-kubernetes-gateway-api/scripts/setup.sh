#!/usr/bin/env bash
# Set up the Gateway API lab: kind cluster, Envoy Gateway, demo app,
# Gateway + HTTPRoute with header, path and canary routing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"

GATEWAY_API_VERSION="v1.3.0"
ENVOY_GATEWAY_VERSION="v1.3.1"

if ! kind get clusters | grep -qx "lab-gateway"; then
  echo "==> Creating kind cluster ..."
  kind create cluster --config "$MANIFESTS/kind-config.yaml"
else
  echo "==> kind cluster lab-gateway already exists."
fi

echo "==> Building demo image ..."
docker build -t lab-demo:32 "$SCRIPT_DIR/../app"

echo "==> Loading image into the kind cluster ..."
kind load docker-image lab-demo:32 --name lab-gateway

echo "==> Installing Gateway API CRDs ($GATEWAY_API_VERSION) ..."
kubectl apply -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"

echo "==> Installing Envoy Gateway ($ENVOY_GATEWAY_VERSION) ..."
kubectl apply -f "https://github.com/envoyproxy/gateway/releases/download/${ENVOY_GATEWAY_VERSION}/install.yaml"

echo "==> Waiting for Envoy Gateway to become ready ..."
kubectl wait --namespace envoy-gateway-system \
  --for=condition=available deployment/envoy-gateway \
  --timeout=300s

echo "==> Applying lab manifests ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"
kubectl apply -f "$MANIFESTS/03-apps.yaml"
kubectl apply -f "$MANIFESTS/01-gateway.yaml"
kubectl apply -f "$MANIFESTS/02-httproute.yaml"

echo "==> Waiting for demo deployments ..."
for deploy in demo-v1 demo-v2; do
  kubectl wait --namespace gateway-demo \
    --for=condition=available "deployment/$deploy" \
    --timeout=300s
done

echo "==> Waiting for the Gateway to be programmed ..."
kubectl wait --namespace gateway-demo \
  --for=condition=Programmed gateway/web-gateway \
  --timeout=300s

echo
echo "==> Done. Envoy listens on the Gateway's proxy Service (type LoadBalancer)."
echo "    In kind there is no cloud load balancer, so port-forward it:"
echo
echo "    SVC=\$(kubectl get svc -n envoy-gateway-system \\"
echo "      -l gateway.envoyproxy.io/owning-gateway-name=web-gateway \\"
echo "      -o jsonpath='{.items[0].metadata.name}')"
echo "    kubectl port-forward -n envoy-gateway-system \"svc/\$SVC\" 8080:80"
echo
echo "    Then try:  curl http://localhost:8080/"
echo "                curl -H 'X-Version: v2' http://localhost:8080/"
echo "                curl http://localhost:8080/api/status"
