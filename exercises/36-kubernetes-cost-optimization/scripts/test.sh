#!/usr/bin/env bash
# Checks for the cost-optimization lab: both Deployments up, guardrails
# in place, quota actually enforced, HPA present, VPA recommending, and
# the right-sized Deployment genuinely cheaper than the wasteful one.
set -euo pipefail

NS="cost-demo"

fail() { echo "FAIL: $*" >&2; exit 1; }

# Convert a CPU quantity ("2", "100m", "250m") to millicores.
to_millicores() {
  case "$1" in
    *m) echo "${1%m}" ;;
    *) echo $(( $1 * 1000 )) ;;
  esac
}

echo "==> Checking Deployments ..."
for d in demo-wasteful demo-rightsized; do
  kubectl wait --namespace "$NS" \
    --for=condition=available "deployment/$d" \
    --timeout=180s >/dev/null \
    || fail "deployment $d is not available"
  echo "    $d available"
done

echo "==> Checking guardrails ..."
kubectl get limitrange default-resources -n "$NS" >/dev/null \
  || fail "LimitRange default-resources missing"
echo "    LimitRange present"
kubectl get resourcequota team-quota -n "$NS" >/dev/null \
  || fail "ResourceQuota team-quota missing"
echo "    ResourceQuota present"
kubectl get hpa demo-rightsized -n "$NS" >/dev/null \
  || fail "HPA demo-rightsized missing"
echo "    HPA present"

echo "==> Checking the quota is actually enforced ..."
if kubectl run quota-test --image=busybox --restart=Never -n "$NS" \
    --requests='cpu=10' --limits='cpu=10' -- sleep 60 >/dev/null 2>&1; then
  kubectl delete pod quota-test -n "$NS" --ignore-not-found >/dev/null 2>&1 || true
  fail "quota did NOT block a pod requesting 10 CPUs (quota is 7)"
fi
echo "    quota blocked an over-budget pod"

echo "==> Checking the VPA ..."
if kubectl get crd verticalpodautoscalers.autoscaling.k8s.io >/dev/null 2>&1; then
  kubectl get vpa demo-rightsized -n "$NS" >/dev/null \
    || fail "VPA demo-rightsized missing"
  echo "    VPA present (recommendations need a few minutes of traffic;"
  echo "    check with: kubectl get vpa demo-rightsized -n $NS -o yaml)"
else
  echo "    WARNING: VPA CRD not installed, skipping VPA check"
fi

echo "==> Checking the app answers ..."
kubectl port-forward svc/demo-rightsized -n "$NS" 18080:8080 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill $PF_PID 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do
  curl -s http://localhost:18080/healthz >/dev/null 2>&1 && break
  sleep 2
done
curl -s http://localhost:18080/healthz | grep -q '"status": "ok"' \
  || fail "demo-rightsized did not answer /healthz"
echo "    demo-rightsized answers /healthz"
kill $PF_PID 2>/dev/null || true
trap - EXIT

echo "==> Comparing requested CPU (the cost) ..."
wasteful_cpu="$(kubectl get deployment demo-wasteful -n "$NS" \
  -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}')"
rightsized_cpu="$(kubectl get deployment demo-rightsized -n "$NS" \
  -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}')"
wasteful_m="$(to_millicores "$wasteful_cpu")"
rightsized_m="$(to_millicores "$rightsized_cpu")"
echo "    wasteful:    ${wasteful_m}m CPU per pod"
echo "    right-sized: ${rightsized_m}m CPU per pod"
[ "$wasteful_m" -ge $(( rightsized_m * 10 )) ] \
  || fail "right-sized Deployment is not at least 10x cheaper in requested CPU"
echo "    right-sized requests $(( wasteful_m / rightsized_m ))x less CPU for the same app"

echo
echo "All cost-optimization checks passed."
