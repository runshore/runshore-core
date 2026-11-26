output "cluster_name" {
  description = "EKS cluster name."
  value       = aws_eks_cluster.platform.name
}

output "cluster_endpoint" {
  description = "EKS Kubernetes API endpoint."
  value       = aws_eks_cluster.platform.endpoint
  sensitive   = true
}

output "cluster_arn" {
  description = "EKS cluster ARN."
  value       = aws_eks_cluster.platform.arn
}

output "vpc_id" {
  description = "Platform VPC ID."
  value       = aws_vpc.platform.id
}

output "subnet_ids" {
  description = "Platform subnet IDs."
  value       = aws_subnet.public[*].id
}

output "region" {
  description = "AWS region."
  value       = var.region
}

output "get_credentials_command" {
  description = "Command to configure kubectl for EKS."
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${aws_eks_cluster.platform.name}"
}

output "ebs_csi_role_arn" {
  description = "IAM role ARN assumed by the AWS EBS CSI controller."
  value       = aws_iam_role.ebs_csi.arn
}

