# Optional staging router. The narrowly scoped VPC route is a separate opt-in;
# this experiment has no automatic failure handling. Enrolment is external.
variable "enable_tailscale_router" {
  type        = bool
  default     = false
  description = "Crea un router Tailscale experimental sin activar rutas intercloud."
}

variable "enable_tailscale_files_test" {
  type        = bool
  default     = false
  description = "Habilita solo la prueba SMB desde app-a hacia Azure Files."
  validation {
    condition     = !var.enable_tailscale_files_test || var.enable_tailscale_router
    error_message = "La prueba SMB requiere el router Tailscale."
  }
}

variable "enable_tailscale_ha" {
  type        = bool
  default     = false
  description = "Prepara un segundo router AWS para la ruta privada, sin cambiar rutas de aplicación."
  validation {
    condition     = !var.enable_tailscale_ha || (var.enable_tailscale_router && !var.enable_intercloud_vpn)
    error_message = "La preparación HA requiere Tailscale y no admite la VPN administrada simultáneamente."
  }
}

variable "activate_tailscale_ha_routes" {
  type        = bool
  default     = false
  description = "Activa rutas HA solo después de registrar y comprobar todos los routers."
  validation {
    condition     = !var.activate_tailscale_ha_routes || (var.enable_tailscale_ha && var.enable_tailscale_files_test && var.tailscale_ha_routers_verified)
    error_message = "La activación requiere HA, la prueba Files y routers autorizados y verificados."
  }
}

variable "tailscale_ha_routers_verified" {
  type        = bool
  default     = false
  description = "Confirmación operativa de que se autorizaron y probaron los routers HA."
}

variable "tailscale_files_private_ip" {
  type        = string
  default     = ""
  description = "IP privada comprobada del endpoint Azure Files para la prueba acotada."
  validation {
    condition     = !var.enable_tailscale_files_test || (startswith(var.tailscale_files_private_ip, "10.20.11.") && can(cidrhost("${var.tailscale_files_private_ip}/32", 0)))
    error_message = "La prueba SMB requiere una direccion IPv4 valida."
  }
}

variable "tailscale_router_private_ips" {
  type        = list(string)
  default     = ["10.10.11.250", "10.10.12.250"]
  description = "IPv4 privadas fijas de los routers AWS, una en cada subred de aplicación. Son distintas de las direcciones 100.x de Tailscale."
  validation {
    condition = length(var.tailscale_router_private_ips) == 2 && alltrue([
      for i, ip in var.tailscale_router_private_ips : try(
        ip == cidrhost(i == 0 ? "10.10.11.0/24" : "10.10.12.0/24", tonumber(split(".", ip)[3])) &&
        tonumber(split(".", ip)[3]) >= 4 && tonumber(split(".", ip)[3]) <= 254,
        false
      )
    ])
    error_message = "Indica dos IPv4 utilizables, una en 10.10.11.0/24 y otra en 10.10.12.0/24."
  }
}

resource "aws_security_group" "tailscale_router" {
  count       = var.enable_tailscale_router ? 1 : 0
  name        = "${local.prefix}-sg-tailscale-router"
  description = "Router experimental: sin acceso entrante administrativo desde Internet."
  vpc_id      = aws_vpc.main.id
  tags        = merge(local.common_tags, { Name = "${local.prefix}-sg-tailscale-router", Purpose = "tailscale-router" })
}

resource "aws_vpc_security_group_egress_rule" "tailscale_https" {
  count             = var.enable_tailscale_router ? 1 : 0
  security_group_id = aws_security_group.tailscale_router[0].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  description       = "HTTPS de administracion, paquetes y relay Tailscale."
}

resource "aws_vpc_security_group_egress_rule" "tailscale_package_http" {
  count             = var.enable_tailscale_router ? 1 : 0
  security_group_id = aws_security_group.tailscale_router[0].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  description       = "Repositorios Ubuntu autenticados mediante firmas APT."
}

resource "aws_vpc_security_group_egress_rule" "tailscale_dns_tcp" {
  count             = var.enable_tailscale_router ? 1 : 0
  security_group_id = aws_security_group.tailscale_router[0].id
  cidr_ipv4         = var.aws_vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 53
  to_port           = 53
  description       = "DNS TCP dentro de la VPC."
}

resource "aws_vpc_security_group_egress_rule" "tailscale_udp" {
  count             = var.enable_tailscale_router ? 1 : 0
  security_group_id = aws_security_group.tailscale_router[0].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "udp"
  from_port         = 1
  to_port           = 65535
  description       = "UDP saliente para DNS, descubrimiento y transporte Tailscale."
}

# Academy supplies LabInstanceProfile and may deny IAM creation. In accounts
# that permit IAM, keep router administration separate from the ERP runtime:
# the routers do not need ECR access or the ERP application secret.
data "aws_partition" "tailscale_profile" {
  count = var.enable_tailscale_router && var.web_instance_profile_name == "" ? 1 : 0
}

resource "aws_iam_role" "tailscale_router" {
  count = var.enable_tailscale_router && var.web_instance_profile_name == "" ? 1 : 0
  name  = "${local.prefix}-tailscale-router"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
  tags = merge(local.common_tags, { Purpose = "tailscale-router-ssm" })
}

resource "aws_iam_role_policy_attachment" "tailscale_ssm" {
  count      = var.enable_tailscale_router && var.web_instance_profile_name == "" ? 1 : 0
  role       = aws_iam_role.tailscale_router[0].name
  policy_arn = "arn:${data.aws_partition.tailscale_profile[0].partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "tailscale_router" {
  count = var.enable_tailscale_router && var.web_instance_profile_name == "" ? 1 : 0
  name  = "${local.prefix}-tailscale-router"
  role  = aws_iam_role.tailscale_router[0].name
  tags  = merge(local.common_tags, { Purpose = "tailscale-router-ssm" })
}

resource "aws_instance" "tailscale_router" {
  count                  = var.enable_tailscale_router ? (var.enable_tailscale_ha ? 2 : 1) : 0
  ami                    = local.ubuntu_ami_id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.this[count.index == 0 ? "app-a" : "app-b"].id
  private_ip             = var.tailscale_router_private_ips[count.index]
  vpc_security_group_ids = [aws_security_group.tailscale_router[0].id]
  iam_instance_profile   = var.web_instance_profile_name != "" ? var.web_instance_profile_name : aws_iam_instance_profile.tailscale_router[0].name
  source_dest_check      = false
  user_data              = file("${path.module}/../../../scripts/tailscale-router-cloud-init.sh")
  # New private routers need NAT before cloud-init downloads the signed package.
  depends_on = [aws_route.temporary_nat_egress, aws_iam_role_policy_attachment.tailscale_ssm]
  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }
  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }
  # The moving Ubuntu AMI lookup must not replace the only router during an
  # ordinary deploy. Apply security updates and replace it in a planned window.
  lifecycle {
    ignore_changes = [ami, user_data]
  }
  tags = merge(local.common_tags, { Name = "${local.prefix}-tailscale-aws-${count.index == 0 ? "a" : "b"}", Purpose = "tailscale-staging-router" })
}

output "tailscale_staging_router_id" {
  value       = try(aws_instance.tailscale_router[0].id, "")
  description = "Instancia experimental sin rutas activadas."
}

output "tailscale_router_ids" {
  description = "Routers AWS preparados; su sola existencia no activa conmutación."
  value       = aws_instance.tailscale_router[*].id
}

# Scoped proof: only app-a can open SMB to the one approved private endpoint.
resource "aws_route" "tailscale_files_test" {
  count                  = var.enable_tailscale_files_test ? 1 : 0
  route_table_id         = aws_route_table.private["app-a"].id
  destination_cidr_block = "${var.tailscale_files_private_ip}/32"
  network_interface_id   = aws_instance.tailscale_router[0].primary_network_interface_id
}

resource "aws_vpc_security_group_egress_rule" "web_to_tailscale_files_test" {
  count             = var.enable_tailscale_files_test ? 1 : 0
  security_group_id = aws_security_group.web.id
  cidr_ipv4         = "${var.tailscale_files_private_ip}/32"
  ip_protocol       = "tcp"
  from_port         = 445
  to_port           = 445
  description       = "Prueba SMB acotada al Private Endpoint de Azure Files."
}

resource "aws_vpc_security_group_ingress_rule" "tailscale_from_web_files_test" {
  count                        = var.enable_tailscale_files_test ? 1 : 0
  security_group_id            = aws_security_group.tailscale_router[0].id
  referenced_security_group_id = aws_security_group.web.id
  ip_protocol                  = "tcp"
  from_port                    = 445
  to_port                      = 445
  description                  = "Solo pool web al router para la prueba SMB."
}
