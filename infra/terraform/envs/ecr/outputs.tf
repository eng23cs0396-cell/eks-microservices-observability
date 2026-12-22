output "ecr_repository_url" {
  description = "ECR repository URI used for docker push and Kubernetes Deployment"
  value       = module.wishlist_ecr.repository_url
}

output "ecr_registry_id" {
  description = "AWS account ID for the ECR registry"
  value       = module.wishlist_ecr.registry_id
}
