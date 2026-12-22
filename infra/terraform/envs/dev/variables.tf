variable "aws_region" {
  description = "AWS region for the VPC and EKS cluster"
  type        = string
  default     = "ap-southeast-2"
}

variable "project_name" {
  description = "Project tag applied to all AWS resources"
  type        = string
  default     = "aws-eks-microservices-observability"
}

variable "cluster_name" {
  description = "Name of the Amazon EKS cluster"
  type        = string
  default     = "online-boutique-eks"
}

variable "cluster_version" {
  description = "Kubernetes control plane version for EKS"
  type        = string
  default     = "1.36"
}

variable "my_ip_cidr" {
  description = "Public IP (CIDR) allowed to reach the cluster API"
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the EKS VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "single_nat_gateway" {
  description = "Use a single shared NAT Gateway to reduce hourly AWS costs in dev/portfolio environments"
  type        = bool
  default     = true
}

variable "node_instance_types" {
  description = "EC2 instance types for the EKS managed node group"
  type        = list(string)
  default     = ["t3.large"]
}

variable "node_min_size" {
  description = "Minimum worker node count"
  type        = number
  default     = 2
}

variable "node_max_size" {
  description = "Maximum worker node count"
  type        = number
  default     = 4
}

variable "node_desired_size" {
  description = "Desired worker node count"
  type        = number
  default     = 3
}
