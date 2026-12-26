#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if ! kind get clusters | grep -qx priority-lab; then
  kind create cluster --name priority-lab --config manifests/kind-config.yaml
fi

docker build -t priority-lab-app:latest app/
kind load docker-image priority-lab-app:latest --name priority-lab

# Size the requests from the node's real allocatable CPU.
# Allocatable comes back as e.g. "8" or "7500m"; normalise to
# millicores, then filler = 45% each (x2 = 90% reserved) and
# critical = 20%, which cannot fit in the remaining 10%.
allocatable=$(kubectl get nodes \
  -o jsonpath='{.items[0].status.allocatable.cpu}')
read -r filler_cpu critical_cpu < <(python3 - "$allocatable" <<'PY'
import sys

raw = sys.argv[1]
millicores = int(raw[:-1]) if raw.endswith("m") else int(raw) * 1000
print(f"{millicores * 45 // 100}m {millicores * 20 // 100}m")
PY
)
echo "Node allocatable CPU: ${allocatable}"
echo "Filler request each:  ${filler_cpu} (x2)"
echo "Critical request:     ${critical_cpu}"

kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-priorityclasses.yaml

# Fill the node first and let both fillers reach Running, so
# the critical pod genuinely has nowhere to go.
sed "s/__FILLER_CPU__/${filler_cpu}/" \
  manifests/02-filler-deployment.yaml | kubectl apply -f -
kubectl rollout status deployment/filler -n priority-lab --timeout=120s

sed "s/__CRITICAL_CPU__/${critical_cpu}/" \
  manifests/03-critical-deployment.yaml | kubectl apply -f -
kubectl apply -f manifests/04-service.yaml

# The critical pod schedules by preempting a filler; allow
# time for the victim's graceful termination.
kubectl rollout status deployment/critical-app -n priority-lab --timeout=180s

echo
kubectl get pods -n priority-lab
echo
echo "Try it:"
echo "  kubectl get events -n priority-lab --sort-by=.lastTimestamp"
echo "  kubectl port-forward -n priority-lab svc/critical-app 8080:80"
echo "  curl -s localhost:8080/"
