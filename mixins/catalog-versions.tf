# Catalog-wide version policy — overlaid onto every AWS component before init.
#
# Terraform INTERSECTS required_version and required_providers across all .tf
# files in a module, so this file ADDS bounds without replacing the upstream
# component's own versions.tf (we keep its other providers and constraints).
#
# Why upper bounds: Terraform 1.15 and AWS provider 6.x are already GA, so
# without these caps `terraform init -upgrade` would jump off the supported
# baseline. Update deliberately, not implicitly.

terraform {
  required_version = "~> 1.14.0" # latest stable Terraform 1.14.x (1.14.9)

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0" # latest AWS provider v5.x (5.100.0); excludes 6.x
    }
  }
}
