# Catalog-wide version policy for LEGACY vendored components (ADR 0001, D5).
#
# Applied as a Terraform OVERRIDE file: `make vendor` copies this in as
# `catalog-versions_override.tf`. A module may declare `required_providers` only
# ONCE, so a plain second file conflicts with the component's versions.tf
# ("A module may have only one required_providers configuration"). An override
# file instead MERGES into that block per-provider, replacing the aws version
# constraint (and any stale upstream `< 6.0.0` cap) while keeping the
# component's other providers.
#
# Floors sit at the latest stable minor, ceilings at the next major (D5):
# Terraform ~> 1.17.0 (.tool-versions pins 1.17.3) and AWS ~> 6.75.
# OpenTofu ignores required_version in .tf files, so its pin is in
# overlays/opentofu.tofu, copied in as `opentofu_override.tofu` (D4).
# scripts/check-versions.sh checks both against .tool-versions.

terraform {
  required_version = "~> 1.17.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}
