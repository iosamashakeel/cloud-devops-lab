#!/usr/bin/env bash
# Checks for the supply-chain security lab. Verifies Kyverno is
# running, the signature policy is enforced, the signed app is up,
# the unsigned Deployment was never created, the image signature
# verifies, and the SBOM exists and lists packages.
# Run ./scripts/setup.sh, then ./scripts/sign.sh, then this.
set -uo pipefail

PASS=0
FAIL=0

ok()  { echo "  PASS: $1"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR/.."
MANIFESTS="$ROOT/manifests"
SIGNED="localhost:5001/demo-app:v1"
PUBKEY="$ROOT/keys/cosign.pub"

echo "==> Checking the supply-chain security lab ..."
echo

# 1. All manifests parse as YAML (static check, no cluster needed).
if python3 -c "
import glob, sys, yaml
for f in sorted(glob.glob('$MANIFESTS/*.yaml')):
    list(yaml.safe_load_all(open(f)))
print('all manifests parse')
" >/dev/null 2>&1; then
  ok "all manifests in $MANIFESTS parse as YAML"
else
  bad "a manifest in $MANIFESTS does not parse as YAML"
fi

# 2. Kyverno admission controller is available.
if kubectl get deployment kyverno-admission-controller -n kyverno >/dev/null 2>&1; then
  AVAILABLE=$(kubectl get deployment kyverno-admission-controller -n kyverno \
    -o jsonpath='{.status.availableReplicas}')
  if [[ "${AVAILABLE:-0}" -ge 1 ]]; then
    ok "Kyverno admission controller is available ($AVAILABLE replica(s))"
  else
    bad "Kyverno admission controller exists but has no available replicas"
  fi
else
  bad "Kyverno admission controller not found (run ./scripts/setup.sh)"
fi

# 3. The signature policy exists and enforces.
if kubectl get clusterpolicy verify-signed-images >/dev/null 2>&1; then
  ACTION=$(kubectl get clusterpolicy verify-signed-images \
    -o jsonpath='{.spec.validationFailureAction}')
  if [[ "$ACTION" == "Enforce" ]]; then
    ok "ClusterPolicy verify-signed-images is Enforce"
  else
    bad "ClusterPolicy verify-signed-images exists but action is $ACTION, not Enforce"
  fi
  RULE=$(kubectl get clusterpolicy verify-signed-images \
    -o jsonpath='{.spec.rules[0].verifyImages[0].imageReferences[0]}')
  if [[ "$RULE" == "localhost:5001/*" ]]; then
    ok "policy checks signatures for localhost:5001/* images"
  else
    bad "policy image reference is '$RULE', expected localhost:5001/*"
  fi
else
  bad "ClusterPolicy verify-signed-images not found (run ./scripts/sign.sh)"
fi

# 4. The signed Deployment is available.
if kubectl get deployment demo-signed -n supply-chain-demo >/dev/null 2>&1; then
  AVAILABLE=$(kubectl get deployment demo-signed -n supply-chain-demo \
    -o jsonpath='{.status.availableReplicas}')
  if [[ "${AVAILABLE:-0}" -ge 1 ]]; then
    ok "demo-signed Deployment is available ($AVAILABLE replica(s))"
  else
    bad "demo-signed Deployment exists but has no available replicas"
  fi
else
  bad "demo-signed Deployment not found (run ./scripts/sign.sh)"
fi

# 5. The unsigned Deployment was never created (admission blocked it).
if kubectl get deployment demo-unsigned -n supply-chain-demo >/dev/null 2>&1; then
  bad "demo-unsigned Deployment exists — the policy did not block it"
else
  ok "demo-unsigned Deployment does not exist (admission blocked it)"
fi

# 6. The image signature verifies with the lab key.
if [[ -f "$PUBKEY" ]] && cosign verify --key "$PUBKEY" "$SIGNED" >/dev/null 2>&1; then
  ok "cosign verifies the signature on $SIGNED"
else
  bad "cosign could not verify $SIGNED (missing key or bad signature)"
fi

# 7. The SBOM exists and lists packages.
if [[ -f "$ROOT/sbom.spdx.json" ]] && python3 -c "
import json
d = json.load(open('$ROOT/sbom.spdx.json'))
assert d.get('packages'), 'no packages'
print(len(d['packages']))
" >/dev/null 2>&1; then
  COUNT=$(python3 -c "import json; print(len(json.load(open('$ROOT/sbom.spdx.json'))['packages']))")
  ok "sbom.spdx.json exists and lists $COUNT packages"
else
  bad "sbom.spdx.json is missing or has no packages (run ./scripts/sign.sh)"
fi

# 8. The private key is not tracked by git.
if [[ ! -f "$ROOT/keys/cosign.key" ]] || \
   ! git -C "$ROOT" ls-files --error-unmatch keys/cosign.key >/dev/null 2>&1; then
  ok "cosign.key is not tracked in git"
else
  bad "cosign.key is tracked in git — remove it, the signing key must stay private"
fi

echo
echo "==> $PASS passed, $FAIL failed."
[[ "$FAIL" -eq 0 ]]
