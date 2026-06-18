output "cluster_id" {
  value       = yandex_kubernetes_cluster.this.id
  description = "Managed Kubernetes cluster ID"
}

output "get_credentials_cmd" {
  value       = "yc managed-kubernetes cluster get-credentials --external ${yandex_kubernetes_cluster.this.name}"
  description = "Run this to populate kubeconfig"
}

output "backup_bucket" {
  value       = yandex_storage_bucket.backups.bucket
  description = "S3 bucket for WAL-G backups"
}

output "backup_access_key" {
  value       = yandex_iam_service_account_static_access_key.backup.access_key
  description = "Access key for the backup bucket"
  sensitive   = true
}

output "backup_secret_key" {
  value       = yandex_iam_service_account_static_access_key.backup.secret_key
  description = "Secret key for the backup bucket"
  sensitive   = true
}
