#!/usr/bin/env bash
# Set up the supply-chain security lab: a local registry, a kind
# cluster wired to pull from it, Kyverno installed via Helm, and the
# demo image pushed twice — once as :v1 (to be signed later) and
# once as :unsigned (deliberately never signed).
#
# This script does NOT sign anything and does NOT apply the
# Kyverno policy: the policy needs the cosign public key, which
# only exists after ./scripts/sign.sh generates the keypair.
# Run sign.sh next.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR/.."
MANIFESTS="$ROOT/manifests"
REGISTRY_NAME="kind-registry"
REGISTRY_PORT="5001"
CLUSTER_NAME="lab-supply-chain"

missing=()
for tool in docker kind kubectl helm cosign syft; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    missing+=("$tool")
  fi
done
if [[ "${#missing[@]}" -gt 0 ]]; then
  echo "Missing tools: ${missing[*]}"
  echo "Install them first:"
  echo "  docker, kind, kubectl, helm — see the exercise README"
  echo "  cosign — https://github.com/sigstore/cosign/releases"
  echo "  syft   — https://github.com/anchore/syft/releases"
  exit 1
fi

# 1. Local registry (kind docs pattern). The registry must be on
# the kind network so nodes can reach it as kind-registry:5001.
if ! docker ps --format '{{.Names}}' | grep -qx "$REGISTRY_NAME"; then
  echo "==> Starting local registry on localhost:$REGISTRY_PORT ..."
  docker run -d --restart=always -p "127.0.0.1:$REGISTRY_PORT:5000" \
    --name "$REGISTRY_NAME" registry:2 >/dev/null
else
  echo "==> Local registry $REGISTRY_NAME already running."
fi

# 2. kind cluster.
if ! kind get clusters | grep -qx "$CLUSTER_NAME"; then
  echo "==> Creating kind cluster $CLUSTER_NAME ..."
  kind create cluster --config "$MANIFESTS/kind-config.yaml"
else
  echo "==> kind cluster $CLUSTER_NAME already exists."
fi

echo "==> Connecting registry to the kind network ..."
docker network connect kind "$REGISTRY_NAME" 2>/dev/null || true

# 3. Build and push the demo image under both tags. Both tags are
# the same image; only :v1 will be signed, which is the point.
echo "==> Building demo image ..."
docker build -t "localhost:$REGISTRY_PORT/demo-app:v1" "$ROOT/app"
docker tag "localhost:$REGISTRY_PORT/demo-app:v1" \
  "localhost:$REGISTRY_PORT/demo-app:unsigned"

echo "==> Pushing both tags to the local registry ..."
docker push "localhost:$REGISTRY_PORT/demo-app:v1" >/dev/null
docker push "localhost:$REGISTRY_PORT/demo-app:unsigned" >/dev/null

# 4. Kyverno via Helm (the admission controller that enforces the
# signature check). background=false in the policy means Kyverno
# only checks at admission time, never scans existing resources.
echo "==> Installing Kyverno ..."
helm repo add kyverno https://kyverno.github.io/kyverno >/dev/null 2>&1 || true
helm repo update >/dev/null
helm upgrade --install kyverno kyverno/kyverno \
  --namespace kyverno --create-namespace \
  --wait --timeout 300s >/dev/null
kubectl wait --namespace kyverno \
  --for=condition=available deployment/kyverno-admission-controller \
  --timeout=180s

# 5. Namespace only — the policy and the signed Deployment are
# applied by sign.sh, after the keypair exists.
echo "==> Applying the lab namespace ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"

echo
echo "==> Done. Nothing is signed yet, and no policy is enforced."
echo "    Next: sign the image and turn the policy on:"
echo "    ./scripts/sign.sh"
echo
echo "    Then prove the unsigned image is blocked:"
echo "    ./scripts/verify.sh"
