# Control-plane logs, audit included: kept here for audit_log_retention_days
# (D17) and exported to another account when the stack names one (D15).

resource "aws_cloudwatch_log_group" "cluster" {
  name              = "/aws/eks/${var.name}/cluster" # the name EKS writes to
  retention_in_days = var.audit_log_retention_days

  tags = var.tags

  lifecycle {
    precondition {
      condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.audit_log_retention_days)
      error_message = "audit_log_retention_days must be a period CloudWatch Logs accepts, such as 365, 400, 545, 731 or 1096."
    }
  }
}

# To a CloudWatch Logs destination in the adopter's log-archive account. An
# empty pattern sends everything.
resource "aws_cloudwatch_log_subscription_filter" "export" {
  count = var.audit_log_export == "" ? 0 : 1

  name            = "${var.name}-audit-export"
  log_group_name  = aws_cloudwatch_log_group.cluster.name
  destination_arn = var.audit_log_export
  filter_pattern  = ""

  lifecycle {
    precondition {
      condition     = can(regex("^arn:aws[a-z-]*:logs:[a-z0-9-]+:[0-9]{12}:destination:.+$", var.audit_log_export)) && try(split(":", var.audit_log_export)[4] != local.account_id, false)
      error_message = "audit_log_export must be the ARN of a CloudWatch Logs destination in another account, such as arn:aws:logs:us-east-1:210987654321:destination:audit, so control of this account can't erase the trail (D15)."
    }
  }
}
