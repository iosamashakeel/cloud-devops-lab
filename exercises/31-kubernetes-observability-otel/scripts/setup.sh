#!/usr/bin/env bash
# Deploy the tracing lab: namespace, OTel Collector, Jaeger, api, web.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"

echo "==> Building demo images ..."
docker build -t lab-web:31 "$SCRIPT_DIR/../app/web"
docker build -t lab-api:31 "$SCRIPT_DIR/../app/api"

echo "==> Loading images into the kind cluster ..."
kind load docker-image lab-web:31 lab-api:31 --name lab-tracing

echo "==> Applying manifests ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"
kubectl apply -f "$MANIFESTS/01-otel-collector.yaml"
kubectl apply -f "$MANIFESTS/02-jaeger.yaml"
kubectl apply -f "$MANIFESTS/03-api.yaml"
kubectl apply -f "$MANIFESTS/04-web.yaml"

echo "==> Waiting for deployments to become ready ..."
for deploy in otel-collector jaeger api web; do
  kubectl wait --namespace observability \
    --for=condition=available "deployment/$deploy" \
    --timeout=300s
done

echo
echo "==> Done. Try it:"
echo "    curl http://localhost:8080/checkout"
echo "    Jaeger UI: http://localhost:16686  (service: web)"
