variable "name" {
  description = "Name of the state bucket, from the stack (D2). It also names the key alias (alias/<name>). 3 to 63 lowercase letters, digits and hyphens: no dots, which KMS aliases refuse and which break TLS for virtual-hosted S3 requests."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.name))
    error_message = "name must be 3 to 63 lowercase letters, digits and hyphens, starting and ending with a letter or digit. Dots are refused: the key alias alias/<name> can't hold them."
  }
}

variable "tags" {
  description = "Tags for every resource, from the stack (D2)."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "state_access_principals" {
  description = "IAM role or user ARNs that may read and write state: the deploy identity and break-glass (D2). The bucket policy refuses every other principal, so include the identity that applies this component."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.state_access_principals) > 0
    error_message = "state_access_principals must list at least the deploy identity; an empty list would leave the bucket open to every principal IAM allows."
  }

  validation {
    condition     = alltrue([for p in var.state_access_principals : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:(role|user)/[A-Za-z0-9+=,.@_/-]+$", p))])
    error_message = "Each state_access_principals entry must be an IAM role or user ARN, such as arn:aws:iam::123456789012:role/deploy. Wildcards (* and ?) and account roots are refused: ArnNotEquals would read them as patterns."
  }
}

variable "noncurrent_version_retention_days" {
  description = "Days to keep earlier versions of each state file, so a bad apply can be rolled back (D12)."
  type        = number
  default     = 365
  nullable    = false

  validation {
    condition     = var.noncurrent_version_retention_days >= 30 && floor(var.noncurrent_version_retention_days) == var.noncurrent_version_retention_days
    error_message = "noncurrent_version_retention_days must be a whole number of at least 30."
  }
}

# The shared input (D3, D17), declared exactly as in
# components/terraform/test/cluster-interface/variables.shared.tf;
# scripts/check-interface.sh compares them.
variable "kms_rotation_days" {
  description = "Days between automatic rotations of each customer-managed key (D17)."
  type        = number
  default     = 365
  nullable    = false
}
