#!/usr/bin/env bash
# Chaos test: kill the current primary and measure how long the cluster takes
# to elect a new writable primary. Also verifies no committed data is lost.
#
#   ./scripts/failover-test.sh
#
# What it does:
#   1. Writes a sentinel row and remembers the committed value.
#   2. Identifies the primary pod (Patroni role label spilo-role=master).
#   3. Deletes that pod (simulating a node/instance crash).
#   4. Polls until a different pod is promoted to master, timing the gap.
#   5. Re-reads the sentinel from the NEW primary to confirm durability.
set -euo pipefail

PG_NS="${PG_NS:-pg}"
CLUSTER="${CLUSTER:-acid-bank-ha}"
APP_DB="${APP_DB:-bank}"
SUPER_SECRET="postgres.${CLUSTER}.credentials.postgresql.acid.zalan.do"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

primary_pod() {
  kubectl get pods -n "$PG_NS" -l "cluster-name=$CLUSTER,spilo-role=master" \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null
}

# psql helper that runs inside the given pod as the superuser.
psql_in() {
  local pod="$1"; shift
  kubectl exec -n "$PG_NS" "$pod" -c postgres -- \
    psql -U postgres -d "$APP_DB" -tAqc "$*"
}

OLD_PRIMARY="$(primary_pod)"
[[ -n "$OLD_PRIMARY" ]] || { echo "No primary found for $CLUSTER" >&2; exit 1; }
log "Current primary: $OLD_PRIMARY"

# 1. Prepare a sentinel table and write a known value.
SENTINEL="failover_$(date +%s)"
psql_in "$OLD_PRIMARY" "CREATE TABLE IF NOT EXISTS failover_probe(id serial primary key, marker text, ts timestamptz default now());" >/dev/null
psql_in "$OLD_PRIMARY" "INSERT INTO failover_probe(marker) VALUES ('$SENTINEL');" >/dev/null
# Force the commit to all replicas would need synchronous mode; we just give a
# beat for streaming replication to ship the WAL.
sleep 2
log "Wrote sentinel marker '$SENTINEL' on the primary"

# 2. Kill the primary.
log "Deleting primary pod to trigger failover…"
START=$(date +%s.%N)
kubectl delete pod -n "$PG_NS" "$OLD_PRIMARY" --grace-period=0 --force >/dev/null 2>&1 || \
  kubectl delete pod -n "$PG_NS" "$OLD_PRIMARY" >/dev/null

# 3. Wait for a NEW master to appear.
NEW_PRIMARY=""
TIMEOUT=120
while (( $(echo "$(date +%s.%N) - $START < $TIMEOUT" | bc -l) )); do
  CAND="$(primary_pod)"
  if [[ -n "$CAND" && "$CAND" != "$OLD_PRIMARY" ]]; then
    # Confirm it actually accepts writes (not read-only).
    RO="$(psql_in "$CAND" "SHOW transaction_read_only;" 2>/dev/null || echo on)"
    if [[ "$RO" == "off" ]]; then NEW_PRIMARY="$CAND"; break; fi
  fi
  sleep 0.5
done
END=$(date +%s.%N)

[[ -n "$NEW_PRIMARY" ]] || { echo "FAILED: no new primary within ${TIMEOUT}s" >&2; exit 1; }
ELAPSED=$(printf '%.1f' "$(echo "$END - $START" | bc -l)")
log "New primary: $NEW_PRIMARY"
log "Failover completed in ${ELAPSED}s"

# 4. Durability check: the sentinel must survive on the new primary.
GOT="$(psql_in "$NEW_PRIMARY" "SELECT marker FROM failover_probe WHERE marker='$SENTINEL';")"
if [[ "$GOT" == "$SENTINEL" ]]; then
  log "Durability OK: sentinel present on the promoted primary"
else
  echo "DATA LOSS: sentinel '$SENTINEL' not found on new primary!" >&2
  exit 1
fi

cat <<EOF

--------------------------------------------------
 Failover summary
   old primary : $OLD_PRIMARY
   new primary : $NEW_PRIMARY
   failover    : ${ELAPSED}s
   data loss   : none
--------------------------------------------------
EOF
