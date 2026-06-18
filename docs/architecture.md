# Architecture

## Topology

```mermaid
flowchart TB
    subgraph clients[Applications]
        app[bank_app]
        ro[bank_readonly / BI]
    end

    subgraph pooler[PgBouncer pooler · transaction mode]
        pw[(write pooler)]
        pr[(read pooler)]
    end

    subgraph k8s[Kubernetes cluster]
        subgraph pg[Postgres cluster · acid-bank-ha]
            primary[(Primary<br/>spilo-role=master)]
            r1[(Replica 1)]
            r2[(Replica 2)]
        end
        op[Zalando<br/>postgres-operator]
    end

    s3[(S3-compatible storage<br/>Yandex Object Storage)]
    prom[Prometheus] --> graf[Grafana]

    app --> pw --> primary
    ro --> pr --> r1
    ro --> pr --> r2
    primary -- streaming replication --> r1
    primary -- streaming replication --> r2
    primary -- WAL-G archive / PITR --> s3
    op -. manages / failover .-> pg
    pg -- postgres_exporter --> prom
```

## Why these choices

| Concern | Decision | Rationale |
|---|---|---|
| Failover | Patroni (via Spilo image) + Kubernetes endpoints | Battle-tested leader election; the operator wires it up automatically |
| Operator | Zalando postgres-operator | Declarative cluster lifecycle; named in the role we target |
| Read scaling | Replica connection pooler | BI / read traffic hits replicas, not the primary |
| Pooling | PgBouncer, transaction mode | Caps backend connections; protects `max_connections` |
| Backups | WAL-G to S3 + nightly logical dump | Continuous archiving (PITR) **and** a portable logical copy |
| Multi-AZ | Regional managed K8s, 1 node/zone | Survives a single-zone outage on the cloud path |
| Anti-affinity | `enable_pod_antiaffinity: true` | Replicas never co-locate, so killing a node is a real failover |

## Tuning notes (`spec.postgresql.parameters`)

- `shared_buffers = 256MB`, `effective_cache_size = 768MB` — sized to the 1Gi
  pod memory limit (~25% / ~75% split). Re-scale with the pod resources.
- `random_page_cost = 1.1` — SSD-class storage; discourages needless seq scans.
- `wal_compression = on` — smaller WAL → cheaper archiving and faster catch-up.
- `pg_stat_statements` preloaded — query-level stats that the `pg-index-advisor`
  utility (separate repo) consumes to recommend indexes.
