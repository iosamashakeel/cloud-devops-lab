#!/usr/bin/env bash
# Build and push version 1.0.1, then roll the Deployment to it.
# A new tag, not an overwritten one: with IfNotPresent, nodes
# that already cached 1.0.0 would never re-pull a mutated tag.
set -euo pipefail

cd "$(dirname "$0")/.."

docker build --build-arg APP_VERSION=1.0.1 \
  -t localhost:5001/registry-demo:1.0.1 app/
docker push localhost:5001/registry-demo:1.0.1

kubectl set image -n registry-lab deployment/web \
  web=localhost:5001/registry-demo:1.0.1
kubectl rollout status -n registry-lab deployment/web \
  --timeout=180s

echo "Rolled out 1.0.1. Check the version the app reports:"
echo "  kubectl exec -n registry-lab deploy/web -- python3 -c \"import urllib.request; print(urllib.request.urlopen('http://localhost:8080/').read().decode())\""
