#!/usr/bin/env bash
# Rightsizing report for the cost lab: requests vs actual usage per
# workload, and a suggested request for each (95th-percentile rule of
# thumb, approximated here from current usage plus headroom). Read it,
# then decide the numbers yourself — this is a starting point, not an
# autoscaler.
set -euo pipefail

NS="${1:-cost-demo}"

echo "Rightsizing report for namespace $NS"
echo "======================================"
echo

if ! kubectl top pods -n "$NS" >/dev/null 2>&1; then
  echo "metrics-server is not ready yet (kubectl top failed)."
  echo "Wait a minute after setup.sh and run this again."
  exit 1
fi

printf "%-18s %10s %10s %10s %10s\n" "WORKLOAD" "REQ CPU" "USE CPU" "REQ MEM" "USE MEM"
echo "----------------------------------------------------------------------"

for deploy in $(kubectl get deployments -n "$NS" -o jsonpath='{.items[*].metadata.name}'); do
  req_cpu="$(kubectl get deployment "$deploy" -n "$NS" -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}')"
  req_mem="$(kubectl get deployment "$deploy" -n "$NS" -o jsonpath='{.spec.template.spec.containers[0].resources.requests.memory}')"
  read -r use_cpu use_mem <<<"$(kubectl top pods -n "$NS" -l app=cost-demo 2>/dev/null \
    | awk -v d="$deploy" '$1 ~ d {cpu+=$2+0; mem+=$3+0; n++} END {if (n) print cpu "m " mem "Mi"}')"
  printf "%-18s %10s %10s %10s %10s\n" "$deploy" "$req_cpu" "${use_cpu:-?}" "$req_mem" "${use_mem:-?}"
done

echo
echo "Suggested requests (current usage x 1.5 headroom, per pod):"
for deploy in $(kubectl get deployments -n "$NS" -o jsonpath='{.items[*].metadata.name}'); do
  usage="$(kubectl top pods -n "$NS" 2>/dev/null \
    | awk -v d="$deploy" '$1 ~ d {cpu+=$2+0; mem+=$3+0; n++} END {if (n) printf "%.0fm / %.0fMi", cpu/n*1.5, mem/n*1.5}')"
  echo "  $deploy: ${usage:-no usage data yet}"
done

echo
wasteful="$(kubectl get deployment demo-wasteful -n "$NS" -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}' 2>/dev/null || echo "?")"
rightsized="$(kubectl get deployment demo-rightsized -n "$NS" -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}' 2>/dev/null || echo "?")"
echo "Wasteful requests $wasteful CPU per pod; right-sized requests $rightsized."
echo "Same app, same traffic — the difference is capacity you pay for and never use."
