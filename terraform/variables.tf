# =============================================================================
# variables.tf — Parámetros del despliegue
# Los valores personales (IP propia) van en terraform.tfvars, que NO se versiona.
# =============================================================================

variable "region" {
  description = "Región de AWS donde se despliega el entorno"
  type        = string
  default     = "us-east-1" # Única región recomendada en Learner Lab
}

variable "entorno" {
  description = "Valor de la etiqueta Entorno (lista cerrada: Produccion, Staging, Desarrollo, Laboratorio-SRE)"
  type        = string
  default     = "Staging" # Validación del plan de mejora reproduciendo el incidente; Produccion queda como valor objetivo
}

variable "instance_type" {
  description = "Tipo de instancia EC2 para el entorno all-in-one (8 contenedores del caso + 3 de monitoreo)"
  type        = string
  default     = "t3.medium" # 2 vCPU / 4 GiB: con t3.small la instancia se queda sin memoria durante la simulación
}

variable "my_ip_cidr" {
  description = "IP pública del estudiante en formato /32; es el único origen permitido en los puertos de administración"
  type        = string # Sin valor por defecto: se define en terraform.tfvars (fuera del repositorio)
}

variable "alert_email" {
  description = "Correo de soporte que recibe las notificaciones de SNS"
  type        = string
  default     = "h.cuellar@duocuc.cl" # Cuenta institucional del estudiante
}

variable "log_group_name" {
  description = "Log Group que centraliza los logs JSON de las seis plataformas"
  type        = string
  default     = "/andysmotors/eft/plataformas" # Nombre propio de la EFT: evita chocar con el grupo que administra el Terraform de la EP4
}

variable "log_retention_days" {
  description = "Días de retención del Log Group (nunca Never Expire)"
  type        = number
  default     = 14 # Cubre la investigación de un incidente y el ciclo de revisión semanal sin acumular costo indefinido
}

variable "umbral_pagos_rechazados" {
  description = "Pagos rechazados (HTTP 402) por minuto que gatillan la alarma; calibrado con la línea base medida"
  type        = number
  default     = 15 # MEDIDO (Logs Insights): campaña 50 pagos/min, 402 media 2,8/min y máx. 5; con gateway_rechazos (45 %) ≈ 22/min
}

variable "umbral_pagos_lentos" {
  description = "Pagos con duración > 3 s por minuto que gatillan la alarma"
  type        = number
  default     = 5 # Proveedor sano responde en 80–400 ms: la línea base es 0
}

variable "umbral_ingesta_bytes_5min" {
  description = "Bytes ingeridos al Log Group en 5 minutos que gatillan la alarma FinOps (pico esperado de campaña × 1,5)"
  type        = number
  default     = 4000000 # MEDIDO: 1,1 MB/5 min a 6 req/s; con campaña (2,5×) ≈ 2,75 MB → umbral = pico esperado × 1,5 ≈ 4 MB
}
