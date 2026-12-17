# OpenTofu's engine pin for LEGACY vendored components (ADR 0001, D4/D5).
#
# OpenTofu enforces required_version only from .tofu files, and Terraform
# ignores .tofu files, so this pin applies to OpenTofu alone. `make vendor`
# copies it in as `opentofu_override.tofu`; the different base name means it
# doesn't shadow `catalog-versions_override.tf`, whose provider constraint
# both engines read. scripts/check-versions.sh checks it against .tool-versions.

terraform {
  required_version = "~> 1.13.0"
}
