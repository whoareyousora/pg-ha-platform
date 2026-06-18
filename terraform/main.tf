# Managed Kubernetes (regional / multi-AZ) on Yandex Cloud — the "cloud" path
# for running the same HA Postgres platform that kind runs locally.
#
#   terraform init -backend-config=backend.hcl
#   terraform apply
#   yc managed-kubernetes cluster get-credentials --external pg-ha
#
# After the cluster is up, the k8s/ manifests are identical to the local flow.

locals {
  labels = {
    project = "pg-ha-platform"
    managed = "terraform"
  }
}

# --- Network -----------------------------------------------------------------
resource "yandex_vpc_network" "this" {
  name   = "${var.cluster_name}-net"
  labels = local.labels
}

resource "yandex_vpc_subnet" "this" {
  for_each       = toset(var.zones)
  name           = "${var.cluster_name}-${each.value}"
  zone           = each.value
  network_id     = yandex_vpc_network.this.id
  v4_cidr_blocks = [cidrsubnet("10.10.0.0/16", 8, index(var.zones, each.value))]
}

# --- Service accounts --------------------------------------------------------
resource "yandex_iam_service_account" "k8s" {
  name = "${var.cluster_name}-sa"
}

resource "yandex_resourcemanager_folder_iam_member" "k8s_editor" {
  folder_id = var.folder_id
  role      = "editor"
  member    = "serviceAccount:${yandex_iam_service_account.k8s.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "images_puller" {
  folder_id = var.folder_id
  role      = "container-registry.images.puller"
  member    = "serviceAccount:${yandex_iam_service_account.k8s.id}"
}

# --- Regional (multi-AZ) Kubernetes control plane ----------------------------
resource "yandex_kubernetes_cluster" "this" {
  name       = var.cluster_name
  network_id = yandex_vpc_network.this.id
  labels     = local.labels

  master {
    version = var.k8s_version
    regional {
      region = "ru-central1"
      dynamic "location" {
        for_each = var.zones
        content {
          zone      = location.value
          subnet_id = yandex_vpc_subnet.this[location.value].id
        }
      }
    }
    public_ip = true
  }

  service_account_id      = yandex_iam_service_account.k8s.id
  node_service_account_id = yandex_iam_service_account.k8s.id
  depends_on = [
    yandex_resourcemanager_folder_iam_member.k8s_editor,
    yandex_resourcemanager_folder_iam_member.images_puller,
  ]
}

# --- Worker node group (one node per zone) -----------------------------------
resource "yandex_kubernetes_node_group" "this" {
  cluster_id = yandex_kubernetes_cluster.this.id
  name       = "${var.cluster_name}-ng"
  version    = var.k8s_version

  scale_policy {
    fixed_scale { size = var.node_count }
  }

  allocation_policy {
    dynamic "location" {
      for_each = var.zones
      content { zone = location.value }
    }
  }

  instance_template {
    platform_id = "standard-v3"
    resources {
      cores  = var.node_cores
      memory = var.node_memory
    }
    boot_disk {
      type = "network-ssd"
      size = 64
    }
    network_interface {
      subnet_ids = [for z in var.zones : yandex_vpc_subnet.this[z].id]
      nat        = true
    }
  }
}

# --- Object Storage bucket for WAL-G backups / PITR --------------------------
resource "yandex_iam_service_account" "backup" {
  name = "${var.cluster_name}-backup-sa"
}

resource "yandex_resourcemanager_folder_iam_member" "backup_storage" {
  folder_id = var.folder_id
  role      = "storage.editor"
  member    = "serviceAccount:${yandex_iam_service_account.backup.id}"
}

resource "yandex_iam_service_account_static_access_key" "backup" {
  service_account_id = yandex_iam_service_account.backup.id
  description        = "WAL-G S3 backup credentials"
}

resource "yandex_storage_bucket" "backups" {
  bucket     = "${var.cluster_name}-pg-backups"
  access_key = yandex_iam_service_account_static_access_key.backup.access_key
  secret_key = yandex_iam_service_account_static_access_key.backup.secret_key

  anonymous_access_flags {
    read = false
    list = false
  }

  # Yandex Object Storage encrypts data at rest by default. To use a
  # customer-managed key, create a yandex_kms_symmetric_key and reference it via
  # server_side_encryption_configuration { rule { ... kms_master_key_id } }.
  # Lifecycle rule bounds storage cost by expiring old WAL/base backups.
  lifecycle_rule {
    id      = "expire-old-walg"
    enabled = true
    expiration { days = 30 }
  }
}
