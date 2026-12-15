# Task 5: StatusCheckFailed on the runner that hosts the kind cluster.
# EC2 publishes status checks every 60 seconds, so the period is 60.

variable "runner_instance_id" {
  description = "EC2 instance ID of the self-hosted runner that hosts the kind cluster."
  type        = string

  validation {
    condition     = can(regex("^i-[0-9a-f]{8,17}$", var.runner_instance_id))
    error_message = "runner_instance_id must look like an EC2 instance ID (i-...)."
  }
}

variable "alert_email" {
  description = "Optional email address to subscribe to the alert topic. Leave empty for none."
  type        = string
  default     = ""
}

data "aws_caller_identity" "current" {}

# Customer managed key: tfsec fails an unencrypted topic and one on alias/aws/sns,
# and CloudWatch alarms cannot publish to a topic on alias/aws/sns anyway.
data "aws_iam_policy_document" "alerts_key" {
  statement {
    sid       = "AccountAdministration"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }

  statement {
    sid       = "AllowCloudWatchAlarmsToPublish"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
  }
}

resource "aws_kms_key" "alerts" {
  description             = "${var.project} SNS alert topic encryption"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.alerts_key.json

  tags = local.common_tags
}

resource "aws_kms_alias" "alerts" {
  name          = "alias/${var.project}-alerts"
  target_key_id = aws_kms_key.alerts.key_id
}

resource "aws_sns_topic" "alerts" {
  name              = "${var.project}-alerts"
  kms_master_key_id = aws_kms_key.alerts.arn

  tags = local.common_tags
}

resource "aws_sns_topic_subscription" "alerts_email" {
  count     = var.alert_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_cloudwatch_metric_alarm" "runner_status_check" {
  alarm_name        = "${var.project}-runner-status-check-failed"
  alarm_description = "The runner that hosts the kind cluster failed its EC2 status checks for 2 consecutive minutes."

  namespace   = "AWS/EC2"
  metric_name = "StatusCheckFailed"
  dimensions = {
    InstanceId = var.runner_instance_id
  }

  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"

  # No data means the instance (and the kind cluster on it) is down.
  treat_missing_data = "breaching"

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

  tags = local.common_tags
}

output "alerts_topic_arn" {
  description = "ARN of the SNS topic the alarm notifies."
  value       = aws_sns_topic.alerts.arn
}
