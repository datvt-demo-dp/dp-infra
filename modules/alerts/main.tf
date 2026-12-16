# The environment's alarm channel: an SNS topic and a small function that
# forwards what arrives on it to Discord.
#
# The pipelines post their own failures to Discord from the task that failed.
# This covers the failures that have no task to report them -- an ECS service
# that is not running, a database that is out of storage -- so that both land in
# the same place.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.4"
    }
  }
}

resource "aws_sns_topic" "alarms" {
  name = "${var.environment}-data-platform-alarms"

  tags = var.tags
}

data "archive_file" "forwarder" {
  type        = "zip"
  source_file = "${path.module}/lambda/handler.py"
  output_path = "${path.module}/.build/forwarder.zip"
}

data "aws_iam_policy_document" "forwarder_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "forwarder" {
  name_prefix        = "${var.environment}-alarm-fwd-"
  description        = "Forwards ${var.environment} alarms to Discord"
  assume_role_policy = data.aws_iam_policy_document.forwarder_assume.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "forwarder_logs" {
  role       = aws_iam_role.forwarder.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_cloudwatch_log_group" "forwarder" {
  name              = "/aws/lambda/${var.environment}-alarm-forwarder"
  retention_in_days = var.log_retention_days

  tags = var.tags
}

resource "aws_lambda_function" "forwarder" {
  function_name = "${var.environment}-alarm-forwarder"
  description   = "Posts CloudWatch alarms to Discord"
  role          = aws_iam_role.forwarder.arn
  handler       = "handler.handler"
  runtime       = "python3.12"
  architectures = ["arm64"]
  timeout       = 15
  memory_size   = 128

  filename         = data.archive_file.forwarder.output_path
  source_code_hash = data.archive_file.forwarder.output_base64sha256

  environment {
    variables = {
      ENVIRONMENT = var.environment
      # Passed as a plain variable rather than injected from Secrets Manager:
      # a Lambda cannot read a secret without an SDK call, which would mean
      # bundling boto3 and granting it secretsmanager access -- to protect a
      # URL that is already a bearer token with no read access to anything.
      DISCORD_WEBHOOK_URL = var.discord_webhook_url
    }
  }

  depends_on = [aws_cloudwatch_log_group.forwarder]

  tags = var.tags
}

resource "aws_lambda_permission" "sns" {
  statement_id  = "AllowSns"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.forwarder.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.alarms.arn
}

resource "aws_sns_topic_subscription" "forwarder" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.forwarder.arn

  depends_on = [aws_lambda_permission.sns]
}

# A second channel, because a Discord webhook that has been revoked or rate
# limited fails silently and the only sign is alarms that never arrive.
resource "aws_sns_topic_subscription" "email" {
  for_each = toset(var.email_subscriptions)

  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = each.value
}

# --- alarms that are not tied to a single service ---------------------------

resource "aws_cloudwatch_metric_alarm" "database_storage" {
  count = var.database_identifier == null ? 0 : 1

  alarm_name          = "${var.environment}-rds-free-storage-low"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 2
  metric_name         = "FreeStorageSpace"
  namespace           = "AWS/RDS"
  period              = 300
  statistic           = "Average"
  threshold           = var.free_storage_threshold_bytes
  treat_missing_data  = "notBreaching"

  alarm_description = join(" ", [
    "Free storage on the source database is low.",
    "The usual cause is a replication slot nobody is reading:",
    "Postgres retains WAL for an inactive slot until the disk fills.",
  ])

  dimensions = {
    DBInstanceIdentifier = var.database_identifier
  }

  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]

  tags = var.tags
}

# The single most informative metric about a CDC pipeline. If this climbs and
# does not come back down, the slot is not advancing: either the pipeline has
# stopped or it is failing before it flushes its LSN, and the disk is filling.
resource "aws_cloudwatch_metric_alarm" "replication_lag" {
  count = var.database_identifier == null ? 0 : 1

  alarm_name          = "${var.environment}-replication-slot-lag-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 3
  metric_name         = "OldestReplicationSlotLag"
  namespace           = "AWS/RDS"
  period              = 900
  statistic           = "Maximum"
  threshold           = var.replication_lag_threshold_bytes
  treat_missing_data  = "notBreaching"

  alarm_description = join(" ", [
    "The replication slot is not advancing.",
    "Either the CDC pipeline has stopped, or it is failing before it confirms",
    "its flush position. Until it advances, Postgres keeps every WAL segment.",
  ])

  dimensions = {
    DBInstanceIdentifier = var.database_identifier
  }

  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]

  tags = var.tags
}
