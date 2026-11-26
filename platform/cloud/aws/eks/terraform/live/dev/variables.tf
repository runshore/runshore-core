variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-2"
}

variable "environment" {
  description = "Deployment environment."
  type        = string
  default     = "dev"
}

variable "project_name" {
  description = "Project name."
  type        = string
  default     = "database-assessment-platform"
}

variable "cluster_name" {
  description = "EKS cluster name."
  type        = string
  default     = "database-assessment-platform-eks"
}

variable "vpc_name" {
  description = "VPC name."
  type        = string
  default     = "database-assessment-platform-vpc"
}

variable "vpc_cidr" {
  description = "VPC CIDR."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDRs."
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "kubernetes_version" {
  description = "Optional EKS Kubernetes version."
  type        = string
  default     = null
}

variable "node_count" {
  description = "Desired managed node count."
  type        = number
  default     = 3
}

variable "node_min_count" {
  description = "Minimum managed node count."
  type        = number
  default     = 1
}

variable "node_max_count" {
  description = "Maximum managed node count."
  type        = number
  default     = 3
}

variable "node_instance_type" {
  description = "EC2 instance type for EKS managed nodes."
  type        = string
  default     = "m6i.xlarge"
}

variable "node_disk_size" {
  description = "EBS root disk size in GiB."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Common resource tags."
  type        = map(string)
  default = {
    project     = "database-assessment-platform"
    environment = "dev"
    managed_by  = "terraform"
  }
}
