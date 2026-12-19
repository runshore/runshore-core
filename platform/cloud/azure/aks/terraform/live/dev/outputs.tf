output "resource_group_name" {
  value = azurerm_resource_group.platform.name
}

output "cluster_name" {
  value = azurerm_kubernetes_cluster.platform.name
}

output "cluster_id" {
  value = azurerm_kubernetes_cluster.platform.id
}

output "kubernetes_version" {
  value = azurerm_kubernetes_cluster.platform.kubernetes_version
}

output "node_resource_group" {
  value = azurerm_kubernetes_cluster.platform.node_resource_group
}

output "aks_subnet_id" {
  value = azurerm_subnet.aks.id
}

output "get_credentials_command" {
  value = "az aks get-credentials --resource-group ${azurerm_resource_group.platform.name} --name ${azurerm_kubernetes_cluster.platform.name} --overwrite-existing"
}
