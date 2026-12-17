# Floci local-emulator provider overlay (LOCAL DEV ONLY — never vendored into a
# consuming project, never committed inside a component).
#
# The vendored Cloud Posse components ship a provider.tf that assumes a role
# derived from the `account-map` component's remote state. That chain needs real
# AWS Organizations + an S3 state backend, neither of which a local emulator
# provides. `make floci-plan` deletes that provider.tf and drops THIS file in
# its place so the component talks straight to Floci (http://localhost:4566)
# with throwaway credentials and no role assumption.
#
# The emulator endpoint comes from the AWS_ENDPOINT_URL env var, which the AWS
# provider honors globally (>= 5.21, so any version inside the catalog's AWS constraint) for every service.
# `make floci-plan` and the floci-smoke workflow both export it
# (AWS_ENDPOINT_URL=http://localhost:4566). This beats a per-service `endpoints`
# block: that block only covered a handful of services, so any component using
# an unlisted one would silently hit real AWS instead of Floci.

provider "aws" {
  region     = "us-east-1"
  access_key = "test"
  secret_key = "test"

  # Talk to the emulator, not AWS, and skip the calls that need a real account.
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
}
