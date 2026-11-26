variable "project_id" {
  description = "GCP project ID."
  type        = string
}

variable "region" {
  description = "GCP region."
  type        = string
  default     = "europe-west2"
}

variable "network_name" {
  description = "VPC network name."
  type        = string
  default     = "database-assessment-platform-vpc"
}

variable "subnet_name" {
  description = "GKE subnet name."
  type        = string
  default     = "database-assessment-platform-gke-subnet"
}

variable "subnet_cidr" {
  description = "Primary subnet CIDR."
  type        = string
  default     = "10.50.0.0/20"
}

variable "pods_cidr" {
  description = "Secondary CIDR for Kubernetes pods."
  type        = string
  default     = "10.52.0.0/16"
}

variable "services_cidr" {
  description = "Secondary CIDR for Kubernetes services."
  type        = string
  default     = "10.53.0.0/20"
}

variable "cluster_name" {
  description = "GKE cluster name."
  type        = string
  default     = "database-assessment-platform-gke"
}

variable "node_count" {
  description = "Nodes PER ZONE -- the cluster is regional (3 zones), so 1 = 3 nodes. node_count is PER ZONE."
  type        = number
  default     = 1

  validation {
    condition     = var.node_count >= 1
    error_message = "node_count must be at least 1."
  }
}

variable "machine_type" {
  description = "GCE machine type for GKE nodes."
  type        = string
  default     = "e2-standard-4"
}

variable "disk_size_gb" {
  description = "Boot disk size for GKE nodes."
  type        = number
  default     = 64
}

variable "labels" {
  description = "Common GCP labels."
  type        = map(string)
  default = {
    project     = "database-assessment-platform"
    environment = "dev"
    managed_by  = "terraform"
  }
}
