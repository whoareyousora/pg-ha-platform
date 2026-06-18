# Security & compliance posture

This platform is built for a regulated (fintech) context. The controls below map
to common **SOC 2 / HIPAA / GDPR** expectations. Nothing here is a substitute for
a formal audit — it is the engineering baseline.

## Access control (least privilege)

- The application **never** connects as a superuser. Roles are split:
  - `bank_owner` — owns the schema; used only by migrations (`createdb`).
  - `bank_app` — runtime role; DML only, no DDL, no superuser.
  - `bank_readonly` — analytics/BI; `SELECT` on replicas via the read pooler.
- Roles are declared in `k8s/cluster/postgresql.yaml` and provisioned by the
  operator, so access is reviewable in Git (change history = audit trail).

## Encryption

- **In transit:** TLS enabled on client and replication connections
  (`spec.tls`). Generate the cert/secret before applying:
  ```bash
  openssl req -x509 -newkey rsa:4096 -nodes -days 365 \
    -keyout tls.key -out tls.crt -subj "/CN=acid-bank-ha"
  kubectl -n pg create secret generic acid-bank-ha-tls \
    --from-file=tls.crt --from-file=tls.key --from-file=ca.crt=tls.crt
  ```
- **At rest:** backups encrypted server-side in object storage
  (`server_side_encryption_configuration`, AES256). Enable volume encryption at
  the storage-class / cloud-disk level for the data volumes.

## Audit logging

- `pgaudit` is preloaded and configured to log `ddl,role,write` — every schema
  change, privilege change and data modification is recorded.
- `log_connections` / `log_disconnections` capture session lifecycle for
  forensics.

## Backup integrity (business continuity)

- WAL-G continuous archiving enables **point-in-time recovery** (see
  `docs/failover.md` and the companion `pg-backup-dr` repo).
- A nightly logical dump provides a second, format-independent recovery path.
- Backups must be **restore-tested** on a schedule — a backup you have never
  restored is a hope, not a control.

## Network

- No public load balancer for the database in the local/default config; access
  is via in-cluster services + pooler. On the cloud path, keep the DB on private
  subnets and reach it through a bastion or private endpoint.
