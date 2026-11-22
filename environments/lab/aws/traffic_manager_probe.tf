# The entry is opt-in until the persistent DNS profile has been prepared.
# The health listener accepts only GET /api/health/ready on a separate port;
# user access to port 443 retains its existing security-group restriction.
variable "enable_traffic_manager_probe" {
  type        = bool
  default     = false
  description = "Habilita únicamente la sonda HTTPS pública de preparación para Traffic Manager."
  validation {
    condition     = !var.enable_traffic_manager_probe || (var.traffic_manager_probe_hostname != "" && (var.external_erp_https_enabled || var.enable_managed_erp_tls || var.alb_certificate_arn != ""))
    error_message = "La sonda global requiere un nombre y un certificado HTTPS del ERP."
  }
}

variable "traffic_manager_probe_hostname" {
  type        = string
  default     = ""
  description = "Host HTTPS esperado por el listener exclusivo de preparación."
  validation {
    condition     = var.traffic_manager_probe_hostname == "" || can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", var.traffic_manager_probe_hostname))
    error_message = "La sonda requiere un nombre DNS válido en minúsculas."
  }
}

resource "aws_vpc_security_group_ingress_rule" "traffic_manager_probe" {
  count             = var.enable_traffic_manager_probe ? 1 : 0
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 8443
  to_port           = 8443
  description       = "HTTPS separado para comprobacion publica de preparacion."
}

resource "aws_lb_listener" "traffic_manager_probe" {
  count             = var.enable_traffic_manager_probe ? 1 : 0
  load_balancer_arn = aws_lb.web.arn
  port              = 8443
  protocol          = "HTTPS"
  certificate_arn   = local.erp_alb_certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      status_code  = "404"
      message_body = "Not found"
    }
  }
}

resource "aws_lb_listener_rule" "traffic_manager_probe_ready" {
  count        = var.enable_traffic_manager_probe ? 1 : 0
  listener_arn = aws_lb_listener.traffic_manager_probe[0].arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }

  condition {
    host_header { values = [var.traffic_manager_probe_hostname] }
  }
  condition {
    path_pattern { values = ["/api/health/ready"] }
  }
  condition {
    http_request_method { values = ["GET"] }
  }
}

output "traffic_manager_probe_enabled" {
  description = "Sonda HTTPS para la entrada DNS persistente."
  value       = var.enable_traffic_manager_probe
}

output "traffic_manager_probe_hostname" {
  value = var.traffic_manager_probe_hostname
}
