#!/usr/bin/env bash
# Verify the scheduling lab: pools labelled and tainted, batch
# replicas pinned to the tainted node, web/cache kept off it, and
# web replicas spread across nodes.
set -uo pipefail

FAIL=0
check() {
  if [ "$1" -eq 0 ]; then echo "ok - $2"; else echo "FAIL - $2"; FAIL=1; fi
}

kubectl cluster-info >/dev/null 2>&1
check $? "cluster is reachable"

for deploy in web batch cache; do
  kubectl wait --for=condition=Available -n scheduling-lab \
    "deployment/$deploy" --timeout=60s >/dev/null 2>&1
  check $? "deployment/$deploy is available"
done

# Pool labels and the batch taint are in place.
[ "$(kubectl get node lab-scheduling-worker -o jsonpath='{.metadata.labels.lab-pool}' 2>/dev/null)" = "general" ]
check $? "worker is labelled lab-pool=general"
[ "$(kubectl get node lab-scheduling-worker2 -o jsonpath='{.metadata.labels.lab-pool}' 2>/dev/null)" = "batch" ]
check $? "worker2 is labelled lab-pool=batch"
kubectl get node lab-scheduling-worker2 \
  -o jsonpath='{.spec.taints[*].key}={.spec.taints[*].value}:{.spec.taints[*].effect}' 2>/dev/null \
  | grep -q "dedicated=batch:NoSchedule"
check $? "worker2 carries the dedicated=batch:NoSchedule taint"

# Both batch replicas are pinned to the tainted node.
BATCH_NODES=$(kubectl get pods -n scheduling-lab -l app=batch \
  -o jsonpath='{.items[*].spec.nodeName}' 2>/dev/null)
[ -n "$BATCH_NODES" ] && [ "$(echo "$BATCH_NODES" | tr ' ' '\n' | sort -u)" = "lab-scheduling-worker2" ]
check $? "batch replicas all run on lab-scheduling-worker2 (on: $BATCH_NODES)"

# Nothing without a toleration landed on the tainted node.
OTHER_NODES=$(kubectl get pods -n scheduling-lab -l 'app in (web,cache)' \
  -o jsonpath='{.items[*].spec.nodeName}' 2>/dev/null)
[ -n "$OTHER_NODES" ] && ! echo "$OTHER_NODES" | grep -q "lab-scheduling-worker2"
check $? "web/cache pods kept off the tainted node (on: $OTHER_NODES)"

# Web replicas are spread over more than one node.
WEB_NODE_COUNT=$(kubectl get pods -n scheduling-lab -l app=web \
  -o jsonpath='{.items[*].spec.nodeName}' 2>/dev/null | tr ' ' '\n' | sort -u | wc -l)
[ "$WEB_NODE_COUNT" -ge 2 ]
check $? "web replicas spread across at least 2 nodes (on $WEB_NODE_COUNT)"

# The web app answers through its Service.
kubectl exec -n scheduling-lab deploy/web -- \
  curl -s -m 5 http://web.scheduling-lab.svc.cluster.local:8080/healthz >/dev/null 2>&1
check $? "web answers through its Service"

[ "$FAIL" -eq 0 ] && echo "All checks passed." || { echo "Some checks failed."; exit 1; }
