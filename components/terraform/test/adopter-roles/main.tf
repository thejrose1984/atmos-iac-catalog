# Test fixture: the IAM roles an adopter already has before it deploys aws/eks,
# for its pipeline, break-glass and namespace owners. AWS and Floci both refuse an access
# entry for a role that doesn't exist. Applied by `atmos catalog smoke` only.

data "aws_caller_identity" "current" {}

variable "role_names" {
  description = "Names of the roles to create."
  type        = set(string)
  nullable    = false
}

resource "aws_iam_role" "this" {
  for_each = var.role_names

  name = each.key

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = data.aws_caller_identity.current.account_id }
      Action    = "sts:AssumeRole"
    }]
  })
}
