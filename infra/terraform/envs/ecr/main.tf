module "wishlist_ecr" {
  source = "../../modules/ecr"

  repository_name = var.repository_name
  force_delete    = true
  max_image_count = 10
}
