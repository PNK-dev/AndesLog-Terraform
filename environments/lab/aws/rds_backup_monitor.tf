variable "rds_backup_monitor_enabled" {
  description = "Activa la supervisión del punto recuperable regional; se pausa junto a RDS."
  type        = bool
  default     = true
}

data "archive_file" "rds_backup_monitor" {
  count       = var.enable_rds_backup_replication ? 1 : 0
  type        = "zip"
  output_path = "${path.module}/.terraform/andeslog-rds-backup-monitor.zip"
  source {
    filename = "rds_backup_monitor.py"
    content  = file("${path.module}/../../../scripts/rds_backup_monitor.py")
  }
}

data "aws_partition" "rds_backup_monitor" {
  count = var.enable_rds_backup_replication ? 1 : 0
}

# Academy cannot create roles and supplies LabRole through the existing
# externally configured Lambda role; a normal account gets a separate role.
resource "aws_iam_role" "rds_backup_monitor" {
  count = var.enable_rds_backup_replication && var.tailscale_ha_lambda_role_arn == "" ? 1 : 0
  name  = "${local.prefix}-rds-backup-monitor"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
  tags = merge(local.common_tags, { Purpose = "regional-backup-monitor" })
}

# RDS actions were generated with iam-policy-autopilot against the monitor
# source; wildcard resource names are limited to the destination region/account.
resource "aws_iam_role_policy" "rds_backup_monitor" {
  count = var.enable_rds_backup_replication && var.tailscale_ha_lambda_role_arn == "" ? 1 : 0
  name  = "${local.prefix}-rds-backup-monitor"
  role  = aws_iam_role.rds_backup_monitor[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = ["rds:DescribeDBInstanceAutomatedBackups"]
      Resource = [
        "arn:${data.aws_partition.rds_backup_monitor[0].partition}:rds:${var.aws_dr_region}:${data.aws_caller_identity.current.account_id}:auto-backup:*",
        "arn:${data.aws_partition.rds_backup_monitor[0].partition}:rds:${var.aws_dr_region}:${data.aws_caller_identity.current.account_id}:db:*"
      ]
    }]
  })
}

resource "aws_iam_role_policy_attachment" "rds_backup_monitor_logging" {
  count      = var.enable_rds_backup_replication && var.tailscale_ha_lambda_role_arn == "" ? 1 : 0
  role       = aws_iam_role.rds_backup_monitor[0].name
  policy_arn = "arn:${data.aws_partition.rds_backup_monitor[0].partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_cloudwatch_log_group" "rds_backup_monitor" {
  count             = var.enable_rds_backup_replication ? 1 : 0
  name              = "/aws/lambda/${local.prefix}-rds-backup-monitor"
  retention_in_days = 14
  tags              = merge(local.common_tags, { Purpose = "regional-backup-monitor" })
}

resource "aws_lambda_function" "rds_backup_monitor" {
  count                          = var.enable_rds_backup_replication ? 1 : 0
  function_name                  = "${local.prefix}-rds-backup-monitor"
  role                           = var.tailscale_ha_lambda_role_arn != "" ? var.tailscale_ha_lambda_role_arn : aws_iam_role.rds_backup_monitor[0].arn
  runtime                        = "python3.12"
  handler                        = "rds_backup_monitor.handler"
  filename                       = data.archive_file.rds_backup_monitor[0].output_path
  source_code_hash               = data.archive_file.rds_backup_monitor[0].output_base64sha256
  timeout                        = 30
  memory_size                    = 256
  reserved_concurrent_executions = 1
  environment {
    variables = {
      BACKUP_ARN    = aws_db_instance_automated_backups_replication.regional[0].id
      BACKUP_REGION = var.aws_dr_region
      DATABASE_ID   = aws_db_instance.main.identifier
    }
  }
  depends_on = [aws_cloudwatch_log_group.rds_backup_monitor, aws_iam_role_policy.rds_backup_monitor, aws_iam_role_policy_attachment.rds_backup_monitor_logging]
  tags       = merge(local.common_tags, { Purpose = "regional-backup-monitor" })
}

resource "aws_cloudwatch_event_rule" "rds_backup_monitor" {
  count               = var.enable_rds_backup_replication ? 1 : 0
  name                = "${local.prefix}-rds-backup-monitor"
  schedule_expression = "rate(1 minute)"
  state               = var.rds_backup_monitor_enabled ? "ENABLED" : "DISABLED"
  tags                = merge(local.common_tags, { Purpose = "regional-backup-monitor" })
}

resource "aws_cloudwatch_event_target" "rds_backup_monitor" {
  count = var.enable_rds_backup_replication ? 1 : 0
  rule  = aws_cloudwatch_event_rule.rds_backup_monitor[0].name
  arn   = aws_lambda_function.rds_backup_monitor[0].arn
}

resource "aws_lambda_permission" "rds_backup_monitor" {
  count         = var.enable_rds_backup_replication ? 1 : 0
  statement_id  = "AllowEventBridgeSchedule"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.rds_backup_monitor[0].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.rds_backup_monitor[0].arn
}

resource "aws_cloudwatch_metric_alarm" "rds_backup_recovery_age" {
  count               = var.enable_rds_backup_replication ? 1 : 0
  alarm_name          = "${local.prefix}-rds-regional-recovery-age"
  alarm_description   = "Regional RDS recovery point is older than five minutes or the monitor has no data."
  namespace           = "AndesLog/BackupDR"
  metric_name         = "RestorePointAgeSeconds"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  comparison_operator = "GreaterThanThreshold"
  threshold           = 300
  treat_missing_data  = "breaching"
  dimensions          = { Database = aws_db_instance.main.identifier, Destination = var.aws_dr_region }
  actions_enabled     = var.rds_backup_monitor_enabled
  alarm_actions       = var.notification_email == "" ? [] : [aws_sns_topic.alarm_email[0].arn]
  ok_actions          = var.notification_email == "" ? [] : [aws_sns_topic.alarm_email[0].arn]
  tags                = merge(local.common_tags, { Purpose = "regional-backup-monitor" })
}
