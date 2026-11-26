provider "azurerm" {
  features {
    resource_group {
      # DESTROY removes the group with the backup storage accounts the database
      # deploys create in it (not Terraform-managed) -- same as AWS's backup bucket.
      prevent_deletion_if_contains_resources = false
    }
  }
  subscription_id = var.subscription_id
}
