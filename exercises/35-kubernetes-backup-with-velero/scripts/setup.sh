#!/usr/bin/env bash
# Set up the backup lab: kind cluster, MinIO as S3 storage, Velero,
# and the demo app with a PVC so a restore has real data to prove.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTS="$SCRIPT_DIR/../manifests"
VELERO_VERSION="v1.14.1"
VELERO_PLUGIN="velero/velero-plugin-for-aws:v1.9.0"
MINIO_USER="minioadmin"
MINIO_PASS="minioadmin"
VELERO_BIN="${VELERO_BIN:-$HOME/.local/bin/velero}"

if ! kind get clusters | grep -qx "lab-backup"; then
  echo "==> Creating kind cluster ..."
  kind create cluster --config "$MANIFESTS/kind-config.yaml"
else
  echo "==> kind cluster lab-backup already exists."
fi

echo "==> Building demo image ..."
docker build -t lab-demo:35 "$SCRIPT_DIR/../app"

echo "==> Loading image into the kind cluster ..."
kind load docker-image lab-demo:35 --name lab-backup

echo "==> Applying namespaces and MinIO ..."
kubectl apply -f "$MANIFESTS/00-namespace.yaml"
kubectl apply -f "$MANIFESTS/01-minio.yaml"

echo "==> Waiting for MinIO ..."
kubectl wait --namespace velero \
  --for=condition=available deployment/minio \
  --timeout=180s
kubectl wait --namespace velero \
  --for=condition=complete job/create-velero-bucket \
  --timeout=120s

if [ ! -x "$VELERO_BIN" ]; then
  echo "==> Downloading velero CLI ($VELERO_VERSION) ..."
  mkdir -p "$(dirname "$VELERO_BIN")"
  tmp="$(mktemp -d)"
  curl -sSL -o "$tmp/velero.tar.gz" \
    "https://github.com/vmware-tanzu/velero/releases/download/${VELERO_VERSION}/velero-${VELERO_VERSION}-linux-amd64.tar.gz"
  tar -xzf "$tmp/velero.tar.gz" -C "$tmp"
  cp "$tmp/velero-${VELERO_VERSION}-linux-amd64/velero" "$VELERO_BIN"
  chmod +x "$VELERO_BIN"
  rm -rf "$tmp"
else
  echo "==> velero CLI already installed at $VELERO_BIN"
fi

echo "==> Installing Velero (MinIO as the S3 backend) ..."
cred_file="$(mktemp)"
cat > "$cred_file" <<EOF
[default]
aws_access_key_id = $MINIO_USER
aws_secret_access_key = $MINIO_PASS
EOF
"$VELERO_BIN" install \
  --provider aws \
  --plugins "$VELERO_PLUGIN" \
  --bucket velero \
  --secret-file "$cred_file" \
  --use-volume-snapshots=false \
  --use-node-agent \
  --default-volumes-to-fs-backup \
  --backup-location-config region=minio,s3ForcePathStyle=true,s3Url=http://minio.velero.svc:9000
rm -f "$cred_file"

echo "==> Waiting for Velero ..."
kubectl wait --namespace velero \
  --for=condition=available deployment/velero \
  --timeout=300s

echo "==> Deploying the demo app and the nightly schedule ..."
kubectl apply -f "$MANIFESTS/02-demo.yaml"
kubectl apply -f "$MANIFESTS/03-schedule.yaml"

echo "==> Waiting for the demo app ..."
kubectl wait --namespace backup-demo \
  --for=condition=available deployment/demo \
  --timeout=180s

echo
echo "==> Done. Try it:"
echo "    kubectl port-forward svc/demo -n backup-demo 8080:8080"
echo "    curl -X POST http://localhost:8080/notes -H 'Content-Type: application/json' \\"
echo "      -d '{\"text\": \"first note before the disaster\"}'"
echo "    $VELERO_BIN backup create demo-backup --include-namespaces backup-demo"
echo
echo "    MinIO console: kubectl port-forward svc/minio -n velero 9001:9001"
echo "    (user minioadmin / password minioadmin, bucket 'velero')"
