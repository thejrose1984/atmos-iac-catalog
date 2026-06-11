# Example component — engine-agnostic and provider-free.
#
# Uses the built-in `terraform_data` resource (Terraform >= 1.4, OpenTofu >= 1.6)
# so it can be planned and applied with either engine and needs no cloud provider
# or credentials. Replace this with real infrastructure when you fork the pattern.

resource "terraform_data" "this" {
  # The `enabled` flag is a common Atmos/Cloud Posse convention: a disabled
  # component creates zero resources rather than erroring.
  count = var.enabled ? 1 : 0

  input = {
    name = var.name
    tags = var.tags
  }
}
