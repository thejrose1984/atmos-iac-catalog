# Catalog-wide version policy — overlaid onto every AWS component before init.
#
# Applied as a Terraform OVERRIDE file: `make vendor` copies this in as
# `catalog-versions_override.tf`. A module may declare `required_providers` only
# ONCE, so a plain second file conflicts with the component's versions.tf
# ("A module may have only one required_providers configuration"). An override
# file instead MERGES into that block per-provider — replacing the aws version
# constraint with the cap below while keeping the component's other providers.
# (required_version is likewise overridden to the 1.14 line.)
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
