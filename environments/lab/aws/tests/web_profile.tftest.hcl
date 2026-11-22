mock_provider "aws" {
  alias           = "primary"
  override_during = plan
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}
mock_provider "aws" {
  alias           = "secondary"
  override_during = plan
}
mock_provider "random" { override_during = plan }

variables {
  enable_intercloud_vpn = false
  enable_cloudfront     = false
  notification_email    = ""
}

override_data {
  target = data.aws_availability_zones.available
  values = { names = ["us-east-1a", "us-east-1b"], zone_ids = ["use1-az1", "use1-az2"] }
}

run "managed_web_profile_supports_private_diagnostics" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables { web_instance_profile_name = "" }
  assert {
    condition     = aws_launch_template.web.monitoring[0].enabled
    error_message = "El escalado por CPU necesita métricas detalladas de un minuto."
  }
  assert {
    condition = (
      length(aws_iam_role_policy_attachment.web_ssm) == 1 &&
      aws_iam_role_policy_attachment.web_ssm[0].role == aws_iam_role.web[0].name &&
      aws_iam_role_policy_attachment.web_ssm[0].policy_arn == "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
    )
    error_message = "El perfil web administrado debe permitir que SSM ejecute las comprobaciones privadas del despliegue."
  }
}

run "external_academy_profile_is_not_modified" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables { web_instance_profile_name = "LabInstanceProfile" }
  assert {
    condition = (
      length(aws_iam_role.web) == 0 &&
      length(aws_iam_role_policy_attachment.web_ssm) == 0 &&
      length(aws_iam_instance_profile.web) == 0
    )
    error_message = "El perfil de Academy es externo y Terraform no debe crear ni adjuntar políticas a ese rol."
  }
}
