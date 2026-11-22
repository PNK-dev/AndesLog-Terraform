mock_provider "aws" {
  alias = "primary"
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}
mock_provider "aws" { alias = "secondary" }
mock_provider "random" {}

variables {
  external_erp_certificate_domain = ""
  external_erp_https_enabled      = false
  enable_traffic_manager_probe    = false
  enable_tailscale_router         = false
  enable_tailscale_files_test     = false
}

override_data {
  target = data.aws_availability_zones.available
  values = { names = ["us-east-1a", "us-east-1b"], zone_ids = ["use1-az1", "use1-az2"] }
}

override_data {
  target = data.aws_partition.tailscale_profile[0]
  values = { partition = "aws" }
}

run "router_disabled_by_default" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  assert {
    condition     = length(aws_instance.tailscale_router) == 0
    error_message = "El router experimental debe estar deshabilitado por defecto."
  }
}

run "router_security" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables { enable_tailscale_router = true }
  assert {
    condition = (
      !aws_instance.tailscale_router[0].source_dest_check &&
      aws_instance.tailscale_router[0].metadata_options[0].http_tokens == "required" &&
      aws_instance.tailscale_router[0].root_block_device[0].encrypted &&
      !strcontains(aws_instance.tailscale_router[0].user_data, "tskey-")
    )
    error_message = "El router debe usar IMDSv2, disco cifrado y no incluir claves de registro."
  }
}

run "scoped_files_route" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    enable_tailscale_router     = true
    enable_tailscale_files_test = true
    tailscale_files_private_ip  = "10.20.11.4"
  }
  assert {
    condition = (
      aws_route.tailscale_files_test[0].destination_cidr_block == "10.20.11.4/32" &&
      aws_vpc_security_group_egress_rule.web_to_tailscale_files_test[0].cidr_ipv4 == "10.20.11.4/32" &&
      aws_vpc_security_group_egress_rule.web_to_tailscale_files_test[0].from_port == 445 &&
      aws_vpc_security_group_ingress_rule.tailscale_from_web_files_test[0].from_port == 445
    )
    error_message = "La prueba debe limitarse a SMB hacia un unico Private Endpoint."
  }
}

run "ha_stages_two_routers_in_separate_subnets" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  override_resource {
    target          = aws_subnet.this["app-a"]
    override_during = plan
    values          = { id = "subnet-aaaaaaaa" }
  }
  override_resource {
    target          = aws_subnet.this["app-b"]
    override_during = plan
    values          = { id = "subnet-bbbbbbbb" }
  }
  variables {
    enable_tailscale_router     = true
    enable_tailscale_ha         = true
    enable_tailscale_files_test = true
    tailscale_files_private_ip  = "10.20.11.4"
  }
  assert {
    condition = (
      length(aws_instance.tailscale_router) == 2 &&
      aws_instance.tailscale_router[0].subnet_id == aws_subnet.this["app-a"].id &&
      aws_instance.tailscale_router[1].subnet_id == aws_subnet.this["app-b"].id &&
      aws_instance.tailscale_router[0].private_ip == "10.10.11.250" &&
      aws_instance.tailscale_router[1].private_ip == "10.10.12.250" &&
      aws_instance.tailscale_router[0].iam_instance_profile == aws_iam_instance_profile.tailscale_router[0].name &&
      endswith(aws_iam_role_policy_attachment.tailscale_ssm[0].policy_arn, ":policy/AmazonSSMManagedInstanceCore") &&
      !var.activate_tailscale_ha_routes
    )
    error_message = "La fase inicial debe preparar dos routers en subredes distintas sin activar la conmutación."
  }
}

run "academy_profile_does_not_create_iam_roles" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    enable_tailscale_router   = true
    web_instance_profile_name = "LabInstanceProfile"
  }
  assert {
    condition = (
      length(aws_iam_role.tailscale_router) == 0 &&
      length(aws_iam_instance_profile.tailscale_router) == 0 &&
      aws_instance.tailscale_router[0].iam_instance_profile == "LabInstanceProfile"
    )
    error_message = "El laboratorio académico debe reutilizar el perfil existente sin crear roles IAM."
  }
}

run "router_ips_must_match_their_subnets" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    tailscale_router_private_ips = ["10.10.12.250", "10.10.11.250"]
  }
  expect_failures = [var.tailscale_router_private_ips]
}
