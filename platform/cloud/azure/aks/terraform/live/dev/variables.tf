variable "subscription_id" {
  description = "Azure subscription ID used by the platform."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "uksouth"
}

variable "resource_group_name" {
  description = "Resource group containing the AKS platform."
  type        = string
  default     = "database-assessment-platform-rg"
}

variable "cluster_name" {
  description = "AKS cluster name."
  type        = string
  default     = "database-assessment-platform-aks"
}

variable "dns_prefix" {
  description = "AKS DNS prefix."
  type        = string
  default     = "database-assessment"
}

variable "kubernetes_version" {
  description = "Optional AKS Kubernetes version. Null lets Azure select a supported default."
  type        = string
  default     = null
}

variable "node_count" {
  description = "Initial system node count."
  type        = number
  default     = 3

  validation {
    condition     = var.node_count >= 1
    error_message = "node_count must be at least 1."
  }
}

variable "node_vm_size" {
  description = "Azure VM size for AKS system nodes."
  type        = string
  default     = "Standard_D4s_v5"
}

variable "os_disk_size_gb" {
  description = "OS disk size for AKS nodes."
  type        = number
  default     = 64
}

variable "vnet_name" {
  description = "Azure virtual network name."
  type        = string
  default     = "database-assessment-platform-vnet"
}

variable "vnet_address_space" {
  description = "Address space for the platform virtual network."
  type        = list(string)
  default     = ["10.40.0.0/16"]
}

variable "aks_subnet_name" {
  description = "Subnet used by AKS."
  type        = string
  default     = "aks-subnet"
}

variable "aks_subnet_prefixes" {
  description = "Address prefixes for the AKS subnet."
  type        = list(string)
  default     = ["10.40.0.0/20"]
}

variable "service_cidr" {
  description = "Kubernetes service CIDR."
  type        = string
  default     = "10.41.0.0/16"
}

variable "dns_service_ip" {
  description = "Kubernetes DNS service IP."
  type        = string
  default     = "10.41.0.10"
}

variable "tags" {
  description = "Common Azure resource tags."
  type        = map(string)
  default = {
    project     = "database-assessment-platform"
    environment = "dev"
    managed_by  = "terraform"
  }
}
