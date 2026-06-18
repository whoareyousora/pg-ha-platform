# Failover & recovery runbook

## Automatic failover (what the platform does on its own)

1. Patroni runs in every pod and holds a leader lock via Kubernetes endpoints.
2. If the primary's lease is not renewed (crash, node loss, network partition),
   the remaining replicas race for the lock.
3. The most-caught-up replica wins, is promoted to primary, and the operator
   repoints the `*-master` service at it.
4. The old primary, when it returns, rejoins as a replica (auto-reinit if its
   timeline diverged).

Measure it yourself:

```bash
./scripts/failover-test.sh
```

The script writes a sentinel row, kills the primary, times how long until a new
writable primary exists, and verifies the sentinel survived. Record the result
in the table in the top-level `README.md`.

## Point-in-time recovery (PITR)

WAL-G ships base backups + WAL to S3-compatible storage. To recover to a moment
in time, create a fresh cluster that clones from the archive:

```yaml
# add to spec: in a new postgresql manifest
spec:
  clone:
    cluster: "acid-bank-ha"
    timestamp: "2026-06-19T10:00:00+00:00"   # recover to just before the incident
```

```bash
kubectl apply -f restore-cluster.yaml
# verify data, then cut traffic over to the restored cluster
```

## Manual switchover (zero-downtime maintenance)

To move the primary off a node before draining it (no data loss, planned):

```bash
kubectl exec -n pg <primary-pod> -c postgres -- \
  patronictl switchover acid-bank-ha --candidate <replica-pod> --force
```

## Disaster scenarios & expected behaviour

| Scenario | Expected outcome |
|---|---|
| Single replica dies | No impact; operator recreates it, it re-streams |
| Primary pod/node dies | Automatic failover (see measured time in README) |
| Whole zone down (cloud) | Failover to a replica in another zone (multi-AZ) |
| Accidental data deletion | PITR to just before the bad transaction |
| Storage corruption | Restore latest base backup + replay WAL |
