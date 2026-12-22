variable "aws_region" {
  description = "AWS region for the ECR repository"
  type        = string
  default     = "ap-southeast-2"
}

variable "project_name" {
  description = "Project tag value"
  type        = string
  default     = "aws-eks-microservices-observability"
}

variable "repository_name" {
  description = "ECR repository name for the custom service"
  type        = string
  default     = "wishlist-service"
}
