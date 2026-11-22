variable "create_isolated_network" {
  description = "Crea una VPC sin salida a Internet para una recuperación o prueba aislada."
  type        = bool
  default     = false
}

variable "isolated_vpc_cidr" {
  description = "CIDR de la VPC de restauración opcional; no debe solaparse con redes que se conecten después."
  type        = string
  default     = "10.254.0.0/16"
  validation {
    condition = try(
      can(cidrnetmask(var.isolated_vpc_cidr)) && tonumber(split("/", var.isolated_vpc_cidr)[1]) >= 16 &&
      tonumber(split("/", var.isolated_vpc_cidr)[1]) <= 20 && can(cidrsubnet(var.isolated_vpc_cidr, 8, 1)), false
    )
    error_message = "isolated_vpc_cidr debe ser IPv4 con prefijo de /16 a /20."
  }
}

locals {
  create_isolated_network = var.enable_restore && var.create_isolated_network
  recovery_vpc_id         = var.create_isolated_network ? try(aws_vpc.restore[0].id, "") : var.vpc_id
  recovery_subnet_ids     = var.create_isolated_network ? toset([for subnet in aws_subnet.isolated_restore : subnet.id]) : var.subnet_ids
}

data "aws_availability_zones" "restore" {
  count = local.create_isolated_network ? 1 : 0
  state = "available"
}

resource "aws_vpc" "restore" {
  count                = local.create_isolated_network ? 1 : 0
  cidr_block           = var.isolated_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Project = "andeslog", Purpose = "isolated-erp-restore", Name = "andeslog-restore-${var.recovery_id}" }
}

resource "aws_subnet" "isolated_restore" {
  for_each                = local.create_isolated_network ? { a = 0, b = 1 } : {}
  vpc_id                  = aws_vpc.restore[0].id
  availability_zone       = data.aws_availability_zones.restore[0].names[each.value]
  cidr_block              = cidrsubnet(var.isolated_vpc_cidr, 8, each.value)
  map_public_ip_on_launch = false
  tags                    = { Project = "andeslog", Purpose = "isolated-erp-restore", Name = "andeslog-restore-${var.recovery_id}-${each.key}" }
}

resource "aws_route_table" "isolated_restore" {
  count  = local.create_isolated_network ? 1 : 0
  vpc_id = aws_vpc.restore[0].id
  tags   = { Project = "andeslog", Purpose = "isolated-erp-restore" }
}

resource "aws_route_table_association" "isolated_restore" {
  for_each       = aws_subnet.isolated_restore
  route_table_id = aws_route_table.isolated_restore[0].id
  subnet_id      = each.value.id
}

output "restore_vpc_id" {
  description = "VPC de la restauración, aislada si create_isolated_network está activado."
  value       = local.recovery_vpc_id
}
