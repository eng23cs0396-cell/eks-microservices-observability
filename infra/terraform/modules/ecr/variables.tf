variable "repository_name" {
  description = "Name of the private Amazon ECR repository"
  type        = string
}

variable "force_delete" {
  description = "Allow Terraform to delete the repository even if it contains images"
  type        = bool
  default     = true
}

variable "max_image_count" {
  description = "Maximum number of images to retain via lifecycle policy"
  type        = number
  default     = 10
}

variable "tags" {
  description = "Tags applied to the ECR repository"
  type        = map(string)
  default     = {}
}
