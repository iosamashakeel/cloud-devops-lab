#!/usr/bin/env bash
# Sign the demo image and turn the signature policy on.
#
# 1. Generate a cosign keypair (keys/cosign.key + keys/cosign.pub)
#    if one does not exist yet. Set COSIGN_PASSWORD before running
#    to use a non-empty passphrase; the default is an empty one,
#    which is fine for a local lab and wrong for anything real.
# 2. Sign localhost:5001/demo-app:v1 with cosign.
# 3. Generate an SBOM with syft and attach it to the image, so the
#    image carries its own ingredient list.
# 4. Render the Kyverno policy with the real public key and apply
#    it, then deploy the signed app.
#
# NEVER commit keys/cosign.key. It is the signing key: anyone with
# it can sign any image and pass your policy. In production the key
# lives in a KMS, or you use keyless signing (Fulcio + Rekor) so
# there is no private key file at all. See the README notes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR/.."
MANIFESTS="$ROOT/manifests"
IMAGE="localhost:5001/demo-app:v1"
KEYS="$ROOT/keys"
GENERATED="$ROOT/generated"

export COSIGN_PASSWORD="${COSIGN_PASSWORD:-}"

for tool in cosign syft kubectl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Missing tool: $tool (run ./scripts/setup.sh first — it checks all tools)"
    exit 1
  fi
done

mkdir -p "$KEYS" "$GENERATED"

# 1. Keypair (created once, reused by later runs).
if [[ ! -f "$KEYS/cosign.key" ]]; then
  echo "==> Generating cosign keypair in $KEYS ..."
  echo "    (set COSIGN_PASSWORD first if you want a passphrase)"
  cosign generate-key-pair --output-key-prefix "$KEYS/cosign"
else
  echo "==> Keypair already exists in $KEYS, reusing it."
fi

# 2. Sign the image. The signature is stored in the registry next
# to the image, under the same repository.
echo "==> Signing $IMAGE ..."
cosign sign --key "$KEYS/cosign.key" --yes "$IMAGE"

# 3. SBOM: list every package inside the image, then attach the
# list to the image so anyone can audit what is inside it.
echo "==> Generating SBOM with syft ..."
syft "$IMAGE" -o spdx-json="$ROOT/sbom.spdx.json" >/dev/null
echo "==> Attaching the SBOM to the image ..."
cosign attach sbom --sbom "$ROOT/sbom.spdx.json" --type spdxjson "$IMAGE"

# 4. Render the policy with the real public key and apply it.
# The public key is a multi-line PEM block, so it is injected with
# awk rather than sed (sed cannot hold the newlines safely).
echo "==> Rendering the Kyverno policy with the real public key ..."
PUBKEY="$KEYS/cosign.pub"
awk -v keyfile="$PUBKEY" '
  /{{COSIGN_PUBLIC_KEY}}/ {
    while ((getline line < keyfile) > 0) print "                      " line
    close(keyfile)
    next
  }
  { print }
' "$MANIFESTS/02-kyverno-verify-image.yaml" > "$GENERATED/verify-image-policy.yaml"

echo "==> Applying the signature policy ..."
kubectl apply -f "$GENERATED/verify-image-policy.yaml"
kubectl wait --for=condition=ready clusterpolicy/verify-signed-images \
  --timeout=120s

# 5. Deploy the signed app. Kyverno verifies the signature at
# admission; an unsigned image would be rejected here instead.
echo "==> Deploying the signed app ..."
kubectl apply -f "$MANIFESTS/01-deployment-signed.yaml"
kubectl wait --namespace supply-chain-demo \
  --for=condition=available deployment/demo-signed \
  --timeout=180s

echo
echo "==> Done. The signed app is running and the policy is Enforce."
echo "    Prove the unsigned image is blocked:"
echo "    ./scripts/verify.sh"
