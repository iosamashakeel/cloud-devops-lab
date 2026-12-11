#!/usr/bin/env bash
# Prove the supply-chain controls actually work. This script is
# expected to show failures — an unsigned image that verifies
# cleanly, or an unsigned Deployment that applies, means the lab
# is broken, not that the checks are wrong.
#
# 1. cosign verify passes for :v1 (signed) and fails for
#    :unsigned (never signed).
# 2. Applying the unsigned Deployment is rejected by Kyverno.
# 3. The signed app answers over HTTP, and its attached SBOM can
#    be downloaded from the registry.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR/.."
MANIFESTS="$ROOT/manifests"
SIGNED="localhost:5001/demo-app:v1"
UNSIGNED="localhost:5001/demo-app:unsigned"
PUBKEY="$ROOT/keys/cosign.pub"

export COSIGN_PASSWORD="${COSIGN_PASSWORD:-}"

echo "==> 1. Verify the SIGNED image (should pass) ..."
if cosign verify --key "$PUBKEY" "$SIGNED" >/dev/null 2>&1; then
  echo "    OK: $SIGNED has a valid signature."
else
  echo "    PROBLEM: signed image failed verification."
fi

echo "==> 2. Verify the UNSIGNED image (should fail) ..."
if cosign verify --key "$PUBKEY" "$UNSIGNED" >/dev/null 2>&1; then
  echo "    PROBLEM: unsigned image verified — the signature check is broken."
else
  echo "    OK: $UNSIGNED has no valid signature, as expected."
fi

echo "==> 3. Try to deploy the UNSIGNED image (Kyverno should reject it) ..."
if kubectl apply -f "$MANIFESTS/03-deployment-unsigned.yaml" 2>&1 | tee /tmp/unsigned-apply.log | grep -qi "denied\|blocked\|failed"; then
  echo "    OK: admission rejected the unsigned Deployment."
  grep -i "denied\|blocked\|failed" /tmp/unsigned-apply.log | head -3 | sed 's/^/    /'
else
  echo "    PROBLEM: unsigned Deployment applied — the policy is not enforcing."
fi

echo "==> 4. Check the signed app answers ..."
kubectl port-forward -n supply-chain-demo svc/demo-signed 18080:8080 >/dev/null 2>&1 &
PF_PID=$!
sleep 3
if curl -fsS http://localhost:18080/version 2>/dev/null; then
  echo
  echo "    OK: signed app is serving."
else
  echo "    PROBLEM: could not reach the signed app."
fi
kill "$PF_PID" 2>/dev/null || true

echo "==> 5. Download the attached SBOM from the registry ..."
if cosign download sbom "$SIGNED" > /tmp/downloaded-sbom.json 2>/dev/null; then
  PACKAGES=$(python3 -c "import json; print(len(json.load(open('/tmp/downloaded-sbom.json')).get('packages', [])))" 2>/dev/null || echo "?")
  echo "    OK: SBOM retrieved from the registry ($PACKAGES packages listed)."
else
  echo "    PROBLEM: could not download the attached SBOM."
fi

echo
echo "==> Done. If every line above says OK, the supply chain holds:"
echo "    signed images run, unsigned images do not, and the SBOM"
echo "    tells you exactly what is inside the image."
