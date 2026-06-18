# pg-ha-platform

> Production-style **high-availability PostgreSQL** on Kubernetes, deployed as
> code — automatic failover, connection pooling, continuous backups (PITR),
> observability and a security baseline for regulated (fintech) workloads.

This repository is a self-contained reference implementation you can stand up on
a laptop (kind) in minutes, or on **Yandex Cloud** Managed Kubernetes via
Terraform. The same Kubernetes manifests drive both.

---

## What it demonstrates

- **HA & automatic failover** — 1 primary + 2 streaming replicas managed by the
  [Zalando postgres-operator](https://github.com/zalando/postgres-operator)
  (Patroni under the hood). A primary loss is recovered without human action.
- **Connection pooling** — built-in PgBouncer (transaction mode) in front of
  both the primary (writes) and replicas (reads).
- **Backups & DR** — WAL-G continuous archiving to S3-compatible storage for
  **point-in-time recovery**, plus a nightly logical dump. Runbook in
  [`docs/failover.md`](docs/failover.md).
- **Infrastructure as Code** — Terraform for a multi-AZ Managed K8s cluster +
  Object Storage on Yandex Cloud; Ansible for bare-VM prerequisites.
- **CI/CD** — GitLab CI pipeline: lint → `terraform plan` → manual apply → smoke
  test ([`.gitlab-ci.yml`](.gitlab-ci.yml)).
- **Observability** — `postgres_exporter` sidecar + Prometheus `ServiceMonitor`
  and alert rules (replication lag, no-primary, connection saturation).
- **Security / compliance baseline** — least-privilege roles, TLS, `pgaudit`,
  encrypted backups. Mapped to SOC 2 / HIPAA / GDPR in
  [`docs/security.md`](docs/security.md).

## Architecture

See [`docs/architecture.md`](docs/architecture.md) for the full diagram and the
reasoning behind each choice. In short:

```
apps ──▶ PgBouncer ──▶ Primary ──streaming──▶ Replica×2
                          │
                          └── WAL-G ──▶ S3 (PITR)
operator manages failover · postgres_exporter ──▶ Prometheus/Grafana
```

## Quick start (local, free)

```bash
# Prereqs: docker (running), kind, kubectl, helm
make up        # kind cluster + operator + monitoring + Postgres cluster
make smoke     # end-to-end health check (writes, replication, pooler)
make failover  # kill the primary and measure recovery time
make grafana   # http://localhost:3000  (admin / admin)
make down      # tear everything down
```

## Cloud path (Yandex Cloud)

```bash
cd terraform
terraform init -backend-config=backend.hcl
terraform apply
yc managed-kubernetes cluster get-credentials --external pg-ha
# then the same k8s/ manifests apply unchanged
kubectl apply -f ../k8s/cluster/postgresql.yaml
```

## Failover results

> Filled in from an actual `make failover` run — replace with your numbers.

| Run | Old primary | New primary | Failover time | Data loss |
|-----|-------------|-------------|---------------|-----------|
| 1   | _pod-0_     | _pod-1_     | _… s_         | none      |

## Repository layout

```
kind/        local 3-node cluster definition
k8s/
  operator/  Zalando postgres-operator Helm values
  cluster/   the postgresql custom resource (the HA cluster)
  monitoring/ServiceMonitor + Prometheus alert rules
  backup/    S3 backup secret template (WAL-G)
terraform/   Yandex Cloud Managed K8s + Object Storage
ansible/     bare-VM prerequisites / hardening role
scripts/     bootstrap, smoke test, failover chaos test
docs/        architecture, security, failover runbook
```

## Roadmap / alternatives

- Classic **Patroni + etcd + HAProxy on VMs** variant (Ansible-driven), to show
  HA without an operator.
- CDC to Kafka via **Strimzi + Debezium** (separate `pg-kafka-cdc` repo).

---

*Built as part of an infrastructure / DevOps portfolio with a PostgreSQL focus.*
