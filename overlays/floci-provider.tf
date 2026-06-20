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
# Endpoints are listed per service (works on AWS provider v5, our pinned cap).
# Floci is LocalStack-compatible, so a single AWS_ENDPOINT_URL env var also
# works on newer providers; the explicit block avoids relying on that.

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

  endpoints {
    s3       = "http://localhost:4566"
    dynamodb = "http://localhost:4566"
    ec2      = "http://localhost:4566"
    iam      = "http://localhost:4566"
    sts      = "http://localhost:4566"
    kms      = "http://localhost:4566"
    logs     = "http://localhost:4566"
  }
}
