#!/usr/bin/env bash
# Show what a missing toleration looks like: a pod whose affinity
# demands the batch pool but which does not tolerate its taint
# stays Pending, and the events name the exact rule that blocked
# it. The pod is deleted again at the end.
set -euo pipefail

kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: no-toleration
  namespace: scheduling-lab
spec:
  affinity:
    nodeAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        nodeSelectorTerms:
          - matchExpressions:
              - key: lab-pool
                operator: In
                values:
                  - batch
  # No tolerations: the dedicated=batch:NoSchedule taint on the
  # only matching node refuses this pod.
  containers:
    - name: demo
      image: scheduling-demo:latest
      imagePullPolicy: IfNotPresent
EOF

sleep 5
echo "Pod phase (expect Pending):"
kubectl get pod no-toleration -n scheduling-lab
echo
echo "Why it cannot schedule:"
kubectl describe pod no-toleration -n scheduling-lab | sed -n '/Events:/,$p'

kubectl delete pod no-toleration -n scheduling-lab --wait=false >/dev/null
echo
echo "Deleted the demo pod. Add the toleration from"
echo "manifests/02-deployment-batch.yaml and it would schedule."
