output "cluster_name" {
  description = "Amazon EKS cluster name"
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "Endpoint for the EKS Kubernetes API server"
  value       = module.eks.cluster_endpoint
}

output "vpc_id" {
  description = "ID of the VPC hosting the EKS cluster"
  value       = module.vpc.vpc_id
}

output "aws_lb_controller_role_arn" {
  description = "IAM Role ARN (IRSA) for the AWS Load Balancer Controller service account"
  value       = module.aws_lb_controller_irsa.iam_role_arn
}

output "grafana_cloudwatch_role_arn" {
  description = "IAM Role ARN (IRSA) for Grafana read-only CloudWatch access"
  value       = module.grafana_cloudwatch_irsa.iam_role_arn
}

output "configure_kubectl_command" {
  description = "Command to configure kubectl against this EKS cluster"
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${module.eks.cluster_name}"
}
