#!/usr/bin/env bash
# Verify the multi-tenancy guardrails: namespaces, quotas, network
# isolation, DNS, RBAC and LimitRange defaults.
set -uo pipefail

FAIL=0
check() {
  if [ "$1" -eq 0 ]; then echo "ok - $2"; else echo "FAIL - $2"; FAIL=1; fi
}

kubectl get namespace team-a team-b >/dev/null 2>&1
check $? "namespaces team-a and team-b exist"

kubectl get quota team-a-quota -n team-a >/dev/null 2>&1
check $? "team-a quota exists"
kubectl get quota team-b-quota -n team-b >/dev/null 2>&1
check $? "team-b quota exists"

kubectl wait --for=condition=Available -n team-a deployment/demo-a --timeout=60s >/dev/null 2>&1
check $? "team-a deployment is available"
kubectl wait --for=condition=Available -n team-b deployment/demo-b --timeout=60s >/dev/null 2>&1
check $? "team-b deployment is available"

# Cross-namespace traffic must be blocked.
kubectl exec -n team-a deploy/demo-a -- curl -s -m 3 http://demo-b.team-b.svc.cluster.local:8080/healthz >/dev/null 2>&1
if [ $? -ne 0 ]; then echo "ok - team-a cannot reach team-b"; else echo "FAIL - team-a reached team-b"; FAIL=1; fi

# Same-namespace traffic must work.
kubectl exec -n team-a deploy/demo-a -- curl -s -m 5 http://demo-a.team-a.svc.cluster.local:8080/healthz >/dev/null 2>&1
check $? "team-a reaches its own service"

# DNS must still resolve under default-deny egress.
kubectl exec -n team-a deploy/demo-a -- nslookup demo-a.team-a.svc.cluster.local >/dev/null 2>&1
check $? "DNS resolves inside team-a"

# RBAC: alice can work in team-a, not in team-b, not cluster-wide.
[ "$(kubectl auth can-i create pods -n team-a --as=alice)" = "yes" ]
check $? "alice can create pods in team-a"
[ "$(kubectl auth can-i create pods -n team-b --as=alice)" = "no" ]
check $? "alice cannot create pods in team-b"
[ "$(kubectl auth can-i delete nodes --as=alice)" = "no" ]
check $? "alice cannot delete nodes"

# LimitRange: a pod with no requests gets the defaults.
kubectl run limit-check -n team-a --image=nginx --restart=Never >/dev/null 2>&1
sleep 2
kubectl describe pod limit-check -n team-a 2>/dev/null | grep -q "cpu: *100m"
check $? "LimitRange default request applied to a bare pod"
kubectl delete pod limit-check -n team-a --ignore-not-found >/dev/null 2>&1

[ "$FAIL" -eq 0 ] && echo "All checks passed." || { echo "Some checks failed."; exit 1; }
