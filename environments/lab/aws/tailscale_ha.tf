# HA is staged separately from the active legacy route. New route tables keep
# Terraform from undoing the controller's failover on its next plan.
variable "tailscale_ha_lambda_role_arn" {
  description = "Rol Lambda existente para entornos académicos que no permiten crear uno. Vacío crea uno restringido."
  type        = string
  default     = ""
  validation {
    condition     = var.tailscale_ha_lambda_role_arn == "" || can(regex("^arn:[^:]+:iam::[0-9]{12}:role/.+$", var.tailscale_ha_lambda_role_arn))
    error_message = "El rol Lambda debe ser un ARN IAM válido."
  }
}

variable "tailscale_ha_controller_enabled" {
  description = "Permite pausar el controlador sin eliminar routers ni sus identidades."
  type        = bool
  default     = true
}

output "tailscale_ha_settings" {
  description = "Preferencias no secretas para restaurar la configuración HA desde otro clon."
  value = {
    enabled            = var.enable_tailscale_ha
    routes_active      = var.activate_tailscale_ha_routes
    role_arn           = var.tailscale_ha_lambda_role_arn
    controller_enabled = var.tailscale_ha_controller_enabled
  }
}

resource "aws_vpc_security_group_ingress_rule" "tailscale_ha_from_app" {
  for_each          = var.enable_tailscale_ha ? local.app_subnets : {}
  security_group_id = aws_security_group.tailscale_router[0].id
  cidr_ipv4         = each.value.cidr
  ip_protocol       = "tcp"
  from_port         = 445
  to_port           = 445
  description       = "SMB desde la subred ${each.key} hacia el router HA."
}

resource "aws_route_table" "tailscale_ha" {
  for_each = var.activate_tailscale_ha_routes ? local.app_subnets : {}
  vpc_id   = aws_vpc.main.id
  tags     = merge(local.common_tags, { Name = "${local.prefix}-rt-ha-${each.key}", Purpose = "tailscale-ha" })
}

resource "aws_route" "tailscale_ha_nat" {
  for_each               = var.activate_tailscale_ha_routes && var.enable_temporary_nat ? local.app_subnets : {}
  route_table_id         = aws_route_table.tailscale_ha[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.temporary[each.value.nat_subnet].id
}

resource "aws_route" "tailscale_ha_files" {
  for_each               = var.activate_tailscale_ha_routes ? local.app_subnets : {}
  route_table_id         = aws_route_table.tailscale_ha[each.key].id
  destination_cidr_block = "${var.tailscale_files_private_ip}/32"
  network_interface_id   = aws_instance.tailscale_router[each.key == "app-a" ? 0 : 1].primary_network_interface_id

  lifecycle {
    # The health controller owns this target after initial creation.
    ignore_changes = [network_interface_id]
  }
}

data "archive_file" "tailscale_ha_controller" {
  count       = var.activate_tailscale_ha_routes ? 1 : 0
  type        = "zip"
  output_path = "${path.module}/.terraform/andeslog-tailscale-ha-controller.zip"
  source {
    filename = "tailscale_ha_controller.py"
    content  = file("${path.module}/../../../scripts/tailscale_ha_controller.py")
  }
  source {
    filename = "tailscale_ha_probe.sh"
    content  = file("${path.module}/../../../scripts/tailscale_ha_probe.sh")
  }
}

data "aws_partition" "tailscale_ha" {
  count = var.activate_tailscale_ha_routes ? 1 : 0
}

resource "aws_iam_role" "tailscale_ha" {
  count = var.activate_tailscale_ha_routes && var.tailscale_ha_lambda_role_arn == "" ? 1 : 0
  name  = "${local.prefix}-tailscale-ha-controller"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
  tags = merge(local.common_tags, { Purpose = "tailscale-ha-controller" })
}

resource "aws_iam_role_policy" "tailscale_ha" {
  count = var.activate_tailscale_ha_routes && var.tailscale_ha_lambda_role_arn == "" ? 1 : 0
  name  = "${local.prefix}-tailscale-ha-controller"
  role  = aws_iam_role.tailscale_ha[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["ec2:DescribeRouteTables", "ssm:GetCommandInvocation"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["ec2:ReplaceRoute"]
        Resource = [for route_table in aws_route_table.tailscale_ha : route_table.arn]
      },
      {
        Effect = "Allow"
        Action = ["ssm:SendCommand"]
        Resource = concat(
          [for router in aws_instance.tailscale_router : router.arn],
          ["arn:${data.aws_partition.tailscale_ha[0].partition}:ssm:${var.aws_region}::document/AWS-RunShellScript"]
        )
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.tailscale_ha[0].arn}:*"
      },
      {
        Effect    = "Allow"
        Action    = ["cloudwatch:PutMetricData"]
        Resource  = "*"
        Condition = { StringEquals = { "cloudwatch:namespace" = "AndesLog/TailscaleHA" } }
      }
    ]
  })
}

resource "aws_cloudwatch_log_group" "tailscale_ha" {
  count             = var.activate_tailscale_ha_routes ? 1 : 0
  name              = "/aws/lambda/${local.prefix}-tailscale-ha"
  retention_in_days = 14
  tags              = merge(local.common_tags, { Purpose = "tailscale-ha-controller" })
}

resource "aws_lambda_function" "tailscale_ha" {
  count            = var.activate_tailscale_ha_routes ? 1 : 0
  function_name    = "${local.prefix}-tailscale-ha"
  role             = var.tailscale_ha_lambda_role_arn != "" ? var.tailscale_ha_lambda_role_arn : aws_iam_role.tailscale_ha[0].arn
  runtime          = "python3.12"
  handler          = "tailscale_ha_controller.handler"
  filename         = data.archive_file.tailscale_ha_controller[0].output_path
  source_code_hash = data.archive_file.tailscale_ha_controller[0].output_base64sha256
  timeout          = 55
  # The Python AWS SDK came close to the 128 MB limit during real failover
  # tests; leave headroom so an unavailable router cannot stall the function.
  memory_size                    = 256
  reserved_concurrent_executions = 1

  environment {
    variables = {
      FILES_IP = var.tailscale_files_private_ip
      ROUTERS = jsonencode({
        a = { instance = aws_instance.tailscale_router[0].id, eni = aws_instance.tailscale_router[0].primary_network_interface_id }
        b = { instance = aws_instance.tailscale_router[1].id, eni = aws_instance.tailscale_router[1].primary_network_interface_id }
      })
      ROUTE_TABLES = jsonencode({
        a = aws_route_table.tailscale_ha["app-a"].id
        b = aws_route_table.tailscale_ha["app-b"].id
      })
    }
  }
  depends_on = [aws_cloudwatch_log_group.tailscale_ha, aws_iam_role_policy.tailscale_ha]
  tags       = merge(local.common_tags, { Purpose = "tailscale-ha-controller" })
}

resource "aws_cloudwatch_event_rule" "tailscale_ha" {
  count               = var.activate_tailscale_ha_routes ? 1 : 0
  name                = "${local.prefix}-tailscale-ha"
  schedule_expression = "rate(1 minute)"
  state               = var.tailscale_ha_controller_enabled ? "ENABLED" : "DISABLED"
  tags                = merge(local.common_tags, { Purpose = "tailscale-ha-controller" })
}

resource "aws_cloudwatch_event_target" "tailscale_ha" {
  count = var.activate_tailscale_ha_routes ? 1 : 0
  rule  = aws_cloudwatch_event_rule.tailscale_ha[0].name
  arn   = aws_lambda_function.tailscale_ha[0].arn
}

resource "aws_lambda_permission" "tailscale_ha" {
  count         = var.activate_tailscale_ha_routes ? 1 : 0
  statement_id  = "AllowEventBridgeSchedule"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.tailscale_ha[0].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.tailscale_ha[0].arn
}

resource "aws_cloudwatch_metric_alarm" "tailscale_ha_degraded" {
  count               = var.activate_tailscale_ha_routes ? 1 : 0
  alarm_name          = "${local.prefix}-tailscale-ha-degraded"
  alarm_description   = "Fewer than two routers can negotiate SMB or controller metrics are missing."
  namespace           = "AndesLog/TailscaleHA"
  metric_name         = "HealthyRouters"
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  comparison_operator = "LessThanThreshold"
  threshold           = 2
  treat_missing_data  = "breaching"
  actions_enabled     = var.tailscale_ha_controller_enabled
  alarm_actions       = var.notification_email == "" ? [] : [aws_sns_topic.alarm_email[0].arn]
  ok_actions          = var.notification_email == "" ? [] : [aws_sns_topic.alarm_email[0].arn]
  tags                = merge(local.common_tags, { Purpose = "tailscale-ha-controller" })
}

resource "aws_cloudwatch_metric_alarm" "tailscale_ha_route_error" {
  count               = var.activate_tailscale_ha_routes ? 1 : 0
  alarm_name          = "${local.prefix}-tailscale-ha-route-error"
  alarm_description   = "The scoped Files route is missing, unexpected, or has no healthy router."
  namespace           = "AndesLog/TailscaleHA"
  metric_name         = "RouteErrors"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  actions_enabled     = var.tailscale_ha_controller_enabled
  alarm_actions       = var.notification_email == "" ? [] : [aws_sns_topic.alarm_email[0].arn]
  ok_actions          = var.notification_email == "" ? [] : [aws_sns_topic.alarm_email[0].arn]
  tags                = merge(local.common_tags, { Purpose = "tailscale-ha-controller" })
}
