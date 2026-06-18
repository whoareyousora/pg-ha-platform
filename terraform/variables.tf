variable "cloud_id" {
  type        = string
  description = "Yandex Cloud cloud ID"
}

variable "folder_id" {
  type        = string
  description = "Yandex Cloud folder ID"
}

variable "default_zone" {
  type        = string
  default     = "ru-central1-a"
  description = "Default availability zone"
}

# Spread the managed Kubernetes node group across three zones so the Postgres
# pods (with pod anti-affinity) tolerate a zone failure — multi-AZ HA.
variable "zones" {
  type        = list(string)
  default     = ["ru-central1-a", "ru-central1-b", "ru-central1-d"]
  description = "Zones for the regional master and node group"
}

variable "cluster_name" {
  type    = string
  default = "pg-ha"
}

variable "k8s_version" {
  type    = string
  default = "1.30"
}

variable "node_count" {
  type        = number
  default     = 3
  description = "Worker nodes (one per zone for multi-AZ)"
}

variable "node_cores" {
  type    = number
  default = 2
}

variable "node_memory" {
  type    = number
  default = 8
}
