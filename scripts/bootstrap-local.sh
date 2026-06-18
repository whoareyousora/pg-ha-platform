#!/usr/bin/env bash
# Stand up the full HA PostgreSQL platform on a local kind cluster.
# Idempotent-ish: safe to re-run; existing resources are reused.
#
#   ./scripts/bootstrap-local.sh
#
# Requires: docker (running), kind, kubectl, helm.
set -euo pipefail

CLUSTER_NAME="pg-ha"
OPERATOR_NS="postgres-operator"
PG_NS="pg"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

require() {
  command -v "$1" >/dev/null 2>&1 || { echo "Missing dependency: $1" >&2; exit 1; }
}
for bin in docker kind kubectl helm; do require "$bin"; done
docker info >/dev/null 2>&1 || { echo "Docker daemon is not running." >&2; exit 1; }

# 1. kind cluster -----------------------------------------------------------
if kind get clusters | grep -qx "$CLUSTER_NAME"; then
  log "kind cluster '$CLUSTER_NAME' already exists"
else
  log "Creating kind cluster '$CLUSTER_NAME'"
  kind create cluster --config "$REPO_ROOT/kind/kind-cluster.yaml"
fi
kubectl cluster-info --context "kind-$CLUSTER_NAME" >/dev/null

# 2. Zalando postgres-operator ---------------------------------------------
log "Installing Zalando postgres-operator"
helm repo add postgres-operator-charts \
  https://opensource.zalando.com/postgres-operator/charts/postgres-operator >/dev/null 2>&1 || true
helm repo update >/dev/null
helm upgrade --install postgres-operator \
  postgres-operator-charts/postgres-operator \
  -n "$OPERATOR_NS" --create-namespace \
  -f "$REPO_ROOT/k8s/operator/values.yaml" --wait

# 3. Monitoring stack (kube-prometheus-stack) ------------------------------
log "Installing kube-prometheus-stack"
helm repo add prometheus-community \
  https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update >/dev/null
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace \
  --set grafana.adminPassword=admin --wait || \
  log "monitoring install timed out (non-fatal for the Postgres demo)"

# 4. Postgres cluster -------------------------------------------------------
log "Creating namespace and Postgres cluster"
kubectl create namespace "$PG_NS" --dry-run=client -o yaml | kubectl apply -f -

if [[ -f "$REPO_ROOT/k8s/backup/s3-secret.yaml" ]]; then
  kubectl apply -f "$REPO_ROOT/k8s/backup/s3-secret.yaml"
else
  log "No s3-secret.yaml found — backups disabled for this run (copy from the .example)"
fi

kubectl apply -f "$REPO_ROOT/k8s/cluster/postgresql.yaml"
kubectl apply -f "$REPO_ROOT/k8s/monitoring/servicemonitor.yaml"

log "Waiting for the Postgres pods to become Ready (up to 5 min)…"
kubectl wait --for=condition=Ready pod \
  -l cluster-name=acid-bank-ha -n "$PG_NS" --timeout=300s

log "Cluster is up. Topology:"
kubectl get pods -n "$PG_NS" -l cluster-name=acid-bank-ha \
  -L spilo-role -o wide

cat <<EOF

Next steps:
  - Smoke test:    ./scripts/smoke-test.sh
  - Failover test: ./scripts/failover-test.sh
  - Grafana:       kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
                   (admin / admin)
EOF
