# The only required_providers block and Terraform's pin (ADR 0001, D4);
# OpenTofu's pin is alone in opentofu.tofu.
terraform {
  required_version = "~> 1.17.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}
