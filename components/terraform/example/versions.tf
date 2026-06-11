terraform {
  # `terraform_data` requires Terraform >= 1.4; OpenTofu has it since 1.6.
  # No providers are declared on purpose — this component is provider-free.
  required_version = ">= 1.4.0"
}
