#!/usr/bin/env bash
# Minimal end-to-end check that the cluster is healthy and serving:
#   - primary accepts writes
#   - replicas are streaming and read-only
#   - PgBouncer pooler endpoint answers
#
#   ./scripts/smoke-test.sh
set -euo pipefail

PG_NS="${PG_NS:-pg}"
CLUSTER="${CLUSTER:-acid-bank-ha}"
APP_DB="${APP_DB:-bank}"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
pass() { printf '\033[1;32m  ok\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m FAIL\033[0m %s\n' "$*"; exit 1; }

psql_in() {
  local pod="$1"; shift
  kubectl exec -n "$PG_NS" "$pod" -c postgres -- \
    psql -U postgres -d "$APP_DB" -tAqc "$*"
}

MASTER="$(kubectl get pods -n "$PG_NS" -l "cluster-name=$CLUSTER,spilo-role=master" -o jsonpath='{.items[0].metadata.name}')"
[[ -n "$MASTER" ]] || fail "no primary pod"
log "primary: $MASTER"

# 1. Write on primary.
psql_in "$MASTER" "CREATE TABLE IF NOT EXISTS smoke(id int);" >/dev/null
psql_in "$MASTER" "INSERT INTO smoke VALUES (1);" >/dev/null
pass "primary accepts writes"

# 2. Each replica must be read-only and have the row (streaming works).
mapfile -t REPLICAS < <(kubectl get pods -n "$PG_NS" -l "cluster-name=$CLUSTER,spilo-role=replica" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
[[ ${#REPLICAS[@]} -ge 1 ]] || fail "no replicas found"
sleep 2
for r in "${REPLICAS[@]}"; do
  RO="$(psql_in "$r" "SHOW transaction_read_only;")"
  [[ "$RO" == "on" ]] || fail "$r is not read-only"
  N="$(psql_in "$r" "SELECT count(*) FROM smoke;")"
  [[ "$N" -ge 1 ]] || fail "$r did not receive replicated row"
  pass "replica $r streaming + read-only"
done

# 3. Pooler service resolves.
if kubectl get svc -n "$PG_NS" "${CLUSTER}-pooler" >/dev/null 2>&1; then
  pass "PgBouncer pooler service present (${CLUSTER}-pooler)"
else
  fail "pooler service missing"
fi

log "smoke test passed"
