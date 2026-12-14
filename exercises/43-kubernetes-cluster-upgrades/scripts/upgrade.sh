#!/usr/bin/env bash
# Upgrade a real kubeadm cluster, control plane first, then one
# worker at a time: drain, upgrade the packages, restart kubelet,
# uncordon. Defaults to --dry-run, which only prints the steps.
# Refuses to run against a kind cluster and without a recent etcd
# snapshot. Run the commands on each node as root, or adapt the
# SSH wrapper below to your inventory.
#
#   ./scripts/upgrade.sh --dry-run
#   ./scripts/upgrade.sh --apply 1.31.2
#
# This script runs the control-plane steps on the node it is
# executed on. For each worker it shells out over SSH; set
# WORKERS to the list of worker hostnames, or leave it empty to
# only upgrade the control plane and print the worker commands.
set -euo pipefail

usage() {
  echo "usage: $0 [--dry-run] [--apply <target-version>]"
  echo "  target-version: full version, e.g. 1.31.2 (kubeadm upgrade apply v<version>)"
  exit 1
}

MODE="dry-run"
TARGET=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; TARGET="${2:-}"; shift 2 ;;
    *) usage ;;
  esac
done
[ "$MODE" = "apply" ] && [ -z "$TARGET" ] && usage

# kind nodes are containers, not kubeadm hosts: there is nothing to
# upgrade in place. Upgrade a kind cluster by recreating it on a
# newer node image instead.
if kubectl get nodes -o jsonpath='{.items[0].metadata.name}' 2>/dev/null | grep -q "kind"; then
  echo "Refusing: this looks like a kind cluster. Recreate it on a newer node image instead:"
  echo "  kind create cluster --image kindest/node:v<TARGET> --name <name>"
  exit 1
fi

# The control plane must be kubeadm-built.
if ! command -v kubeadm >/dev/null 2>&1; then
  echo "Refusing: kubeadm not found on this node. This script is for kubeadm clusters only."
  exit 1
fi

run() {
  if [ "$MODE" = "dry-run" ]; then echo "  [dry-run] $*"; else echo "  \$ $*"; "$@"; fi
}

echo "== preflight =="
CURRENT=$(kubeadm version -o short)
echo "  kubeadm now: $CURRENT"
[ "$MODE" = "apply" ] && kubeadm upgrade plan "v$TARGET"

echo "== etcd backup (required before touching the control plane) =="
SNAPSHOT_DIR="${ETCD_SNAPSHOT_DIR:-/var/backups/etcd}"
LATEST=$(ls -t "$SNAPSHOT_DIR"/snapshot-*.db 2>/dev/null | head -1 || true)
if [ "$MODE" = "apply" ]; then
  if [ -z "$LATEST" ] || [ $(( $(date +%s) - $(stat -c %Y "$LATEST") )) -gt 3600 ]; then
    echo "  No etcd snapshot younger than 1 hour in $SNAPSHOT_DIR. Take one first:"
    echo "    ETCDCTL_API=3 etcdctl --endpoints=https://127.0.0.1:2379 \\"
    echo "      --cacert=/etc/kubernetes/pki/etcd/ca.crt \\"
    echo "      --cert=/etc/kubernetes/pki/etcd/server.crt \\"
    echo "      --key=/etc/kubernetes/pki/etcd/server.key snapshot save $SNAPSHOT_DIR/snapshot-\$(date +%Y%m%d-%H%M).db"
    exit 1
  fi
  echo "  recent snapshot found: $LATEST"
else
  echo "  [dry-run] would require an etcd snapshot younger than 1 hour in $SNAPSHOT_DIR"
fi

echo "== control plane upgrade =="
run apt-mark unhold kubeadm
run apt-get update
if [ "$MODE" = "apply" ]; then
  run apt-get install -y "kubeadm=${TARGET}-1.1"
  run kubeadm upgrade apply "v${TARGET}" --yes
else
  echo "  [dry-run] apt-get install -y kubeadm=${TARGET}-1.1"
  echo "  [dry-run] kubeadm upgrade apply v${TARGET} --yes"
fi
run apt-mark hold kubeadm

echo "== control plane node: kubelet + kubectl =="
run apt-mark unhold kubelet kubectl
if [ "$MODE" = "apply" ]; then
  run apt-get install -y "kubelet=${TARGET}-1.1" "kubectl=${TARGET}-1.1"
  run systemctl daemon-reload
  run systemctl restart kubelet
else
  echo "  [dry-run] apt-get install -y kubelet=${TARGET}-1.1 kubectl=${TARGET}-1.1"
  echo "  [dry-run] systemctl daemon-reload && systemctl restart kubelet"
fi
run apt-mark hold kubelet kubectl

echo "== workers (one at a time) =="
WORKERS="${WORKERS:-}"
if [ -z "$WORKERS" ]; then
  echo "  WORKERS is empty — run these steps per worker, one node at a time:"
  echo "    kubectl drain <worker> --ignore-daemonsets --timeout=300s"
  echo "    ssh <worker> 'apt-mark unhold kubeadm && apt-get update && apt-get install -y kubeadm=${TARGET}-1.1 && apt-mark hold kubeadm'"
  echo "    ssh <worker> 'kubeadm upgrade node'"
  echo "    ssh <worker> 'apt-mark unhold kubelet kubectl && apt-get install -y kubelet=${TARGET}-1.1 kubectl=${TARGET}-1.1 && apt-mark hold kubelet kubectl && systemctl daemon-reload && systemctl restart kubelet'"
  echo "    kubectl uncordon <worker>"
  echo "    kubectl get nodes   # confirm the worker reports v${TARGET} before moving on"
else
  for worker in $WORKERS; do
    echo "  -- $worker --"
    run kubectl drain "$worker" --ignore-daemonsets --timeout=300s
    run ssh "$worker" "apt-mark unhold kubeadm && apt-get update && apt-get install -y kubeadm=${TARGET}-1.1 && apt-mark hold kubeadm"
    run ssh "$worker" "kubeadm upgrade node"
    run ssh "$worker" "apt-mark unhold kubelet kubectl && apt-get install -y kubelet=${TARGET}-1.1 kubectl=${TARGET}-1.1 && apt-mark hold kubelet kubectl && systemctl daemon-reload && systemctl restart kubelet"
    run kubectl uncordon "$worker"
    run kubectl wait --for=condition=Ready "node/$worker" --timeout=180s
  done
fi

echo "== verify =="
run kubectl get nodes
run kubectl get pods -A --field-selector=status.phase!=Running,status.phase!=Succeeded

echo "Done. Control plane and workers should all report v${TARGET:-<target>}."
