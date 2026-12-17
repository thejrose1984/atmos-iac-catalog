# Same layout as a catalog-owned component (D4): the only required_providers
# block and Terraform's pin here, OpenTofu's pin alone in opentofu.tofu.
terraform {
  required_version = "~> 1.17.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }
}
