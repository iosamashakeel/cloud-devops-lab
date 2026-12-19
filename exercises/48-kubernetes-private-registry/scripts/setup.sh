#!/usr/bin/env bash
# Start a local registry, create the registry-lab kind cluster
# wired to it, push the demo image, create the imagePullSecret
# and deploy. No `kind load` anywhere: the kubelet pulls.
set -euo pipefail

cd "$(dirname "$0")/.."

# 1. Local registry, reachable from the host on :5001 and from
#    kind nodes as kind-registry:5000 once connected below.
if [ "$(docker inspect -f '{{.State.Running}}' kind-registry 2>/dev/null || true)" != "true" ]; then
  docker run -d --restart=always -p 127.0.0.1:5001:5000 \
    --name kind-registry registry:2
fi

# 2. Cluster with the containerd mirror patch for localhost:5001.
if ! kind get clusters 2>/dev/null | grep -qx "registry-lab"; then
  kind create cluster --name registry-lab \
    --config manifests/kind-config.yaml
fi

# 3. Put the registry on the kind network so nodes can reach it
#    by the name kind-registry.
if [ "$(docker inspect -f '{{json .NetworkSettings.Networks.kind}}' kind-registry)" = "null" ]; then
  docker network connect kind kind-registry
fi

# 4. Build and push the image like a CI pipeline would.
docker build --build-arg APP_VERSION=1.0.0 \
  -t localhost:5001/registry-demo:1.0.0 app/
docker push localhost:5001/registry-demo:1.0.0

# 5. Namespace, pull secret, ServiceAccount, app.
kubectl apply -f manifests/00-namespace.yaml

# The local registry does not check credentials, but the Secret
# must exist and be a valid dockerconfigjson for the pull to
# carry credentials. Against a real private registry, put a
# real token here (and never commit it).
kubectl create secret docker-registry regcred \
  --docker-server=localhost:5001 \
  --docker-username=demo \
  --docker-password=demo-password \
  -n registry-lab \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -f manifests/01-serviceaccount.yaml
kubectl apply -f manifests/02-deployment.yaml
kubectl apply -f manifests/03-service.yaml

kubectl wait --for=condition=Available -n registry-lab \
  deployment/web --timeout=180s

echo "Done. The image came from the registry, not kind load:"
echo "  curl -s http://localhost:5001/v2/_catalog"
echo "  kubectl get pods -n registry-lab"
