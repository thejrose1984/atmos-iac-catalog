# D15, D17. Cover all catalog keys in the region, including the backend.
# The adopter owns the CloudTrail trail, topic policy and subscriptions.
resource "aws_cloudwatch_event_rule" "key_recovery" {
  count = var.alert_destination == "" ? 0 : 1

  name = "${var.name}-kms"
  tags = var.tags
  event_pattern = jsonencode({
    source        = ["aws.kms"]
    "detail-type" = ["AWS API Call via CloudTrail"]
    detail = {
      eventSource = ["kms.amazonaws.com"]
      eventName   = ["ScheduleKeyDeletion", "DisableKey"]
    }
  })
}

resource "aws_cloudwatch_event_target" "key_recovery" {
  count = var.alert_destination == "" ? 0 : 1

  rule = aws_cloudwatch_event_rule.key_recovery[0].name
  arn  = var.alert_destination

  lifecycle {
    precondition {
      condition     = can(regex("^arn:${local.partition}:sns:${data.aws_region.current.region}:[0-9]{12}:[A-Za-z0-9_-]{1,256}$", var.alert_destination))
      error_message = "alert_destination must name a standard SNS topic in the cluster region."
    }
  }
}
