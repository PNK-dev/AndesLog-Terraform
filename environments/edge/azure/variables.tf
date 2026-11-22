variable "subscription_id" {
  description = "Suscripción que conserva la entrada DNS."
  type        = string
  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id debe ser un UUID válido."
  }
}

variable "resource_group_name" {
  description = "Grupo persistente independiente del laboratorio."
  type        = string
  default     = "andeslog-edge-rg"
}

variable "resource_group_location" {
  description = "Región de metadatos del grupo; Traffic Manager es global."
  type        = string
  default     = "westus2"
}

variable "traffic_manager_name" {
  description = "Nombre globalmente único y estable bajo trafficmanager.net."
  type        = string
  validation {
    condition     = length(var.traffic_manager_name) >= 3 && length(var.traffic_manager_name) <= 63 && can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])$", var.traffic_manager_name))
    error_message = "El nombre debe tener 3–63 caracteres minúsculos, dígitos o guiones."
  }
}

variable "erp_hostname" {
  description = "Subdominio HTTPS público que usa el navegador."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", var.erp_hostname))
    error_message = "erp_hostname debe ser un nombre DNS público válido en minúsculas."
  }
}

variable "primary_alb_hostname" {
  description = "DNS AWS del ALB principal, sin esquema, puerto ni ruta."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9-]+\\.[a-z0-9-]+\\.elb\\.amazonaws\\.com$", var.primary_alb_hostname))
    error_message = "El destino primario debe ser un DNS de ALB regional de AWS."
  }
}

variable "recovery_alb_hostname" {
  description = "DNS AWS del ALB regional de recuperación; vacío mientras no esté listo."
  type        = string
  default     = ""
  validation {
    condition     = var.recovery_alb_hostname == "" || can(regex("^[a-z0-9-]+\\.[a-z0-9-]+\\.elb\\.amazonaws\\.com$", var.recovery_alb_hostname))
    error_message = "El destino de recuperación debe ser un DNS de ALB regional de AWS."
  }
}

variable "recovery_mode" {
  description = "Cambio manual al destino DR tras promoción, aislamiento del primario y prueba de escritura."
  type        = bool
  default     = false
  validation {
    condition = !var.recovery_mode || (
      var.recovery_alb_hostname != "" &&
      var.recovery_alb_hostname != var.primary_alb_hostname &&
      var.primary_writer_isolated &&
      var.recovery_writer_verified
    )
    error_message = "DR requiere ALB diferente, primario aislado y base de recuperación promovida y verificada."
  }
}

variable "primary_writer_isolated" {
  description = "Declaración operativa: el primario anterior está aislado de escrituras."
  type        = bool
  default     = false
}

variable "recovery_writer_verified" {
  description = "Declaración operativa: la base DR fue promovida y se probó su escritura."
  type        = bool
  default     = false
}
