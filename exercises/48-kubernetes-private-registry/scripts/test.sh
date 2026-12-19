#!/usr/bin/env bash
# Assert the registry holds the image, the Deployment pulls it,
# the ServiceAccount carries the pull secret, and the app
# answers. Run after setup.sh (and after push-new-version.sh
# the version check accepts either tag).
set -euo pipefail

fail() { echo "FAIL: $1" >&2; exit 1; }

catalog="$(curl -sf http://localhost:5001/v2/_catalog)" \
  || fail "registry catalog not reachable on localhost:5001"
echo "$catalog" | grep -q "registry-demo" \
  || fail "registry-demo missing from catalog: $catalog"
echo "ok: image present in registry catalog"

image="$(kubectl get deployment web -n registry-lab \
  -o jsonpath='{.spec.template.spec.containers[0].image}')"
case "$image" in
  localhost:5001/registry-demo:*) ;;
  *) fail "unexpected deployment image: $image" ;;
esac
echo "ok: deployment pulls $image"

secret="$(kubectl get serviceaccount web -n registry-lab \
  -o jsonpath='{.imagePullSecrets[0].name}')"
[ "$secret" = "regcred" ] \
  || fail "serviceaccount imagePullSecrets is '$secret', want regcred"

type="$(kubectl get secret regcred -n registry-lab \
  -o jsonpath='{.type}')"
[ "$type" = "kubernetes.io/dockerconfigjson" ] \
  || fail "regcred type is '$type'"
echo "ok: pull secret attached via ServiceAccount"

kubectl wait --for=condition=Available -n registry-lab \
  deployment/web --timeout=120s >/dev/null

body="$(kubectl exec -n registry-lab deploy/web -- python3 -c \
  "import urllib.request; print(urllib.request.urlopen('http://localhost:8080/').read().decode())")"
echo "$body" | grep -q "registry-demo version" \
  || fail "unexpected app response: $body"
echo "ok: app answers: $body"

echo "All checks passed."
