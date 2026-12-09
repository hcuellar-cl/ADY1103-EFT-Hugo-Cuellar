# =============================================================================
# cloudwatch.tf — Notificación (SNS), métricas de negocio desde logs, alarmas y dashboard
# Cadena trazable: log JSON → Log Group → filtro métrico → métrica → alarma → SNS → correo
# =============================================================================

locals {
  ns_negocio = "AndysMotors/Negocio" # Namespace propio de las métricas de negocio

  # Etiquetas por dominio (Entorno llega por default_tags)
  tags_sns_negocio = { CentroDeCostos = "CC-2040-COMERCIAL", Responsable = "equipo-comercial", Proyecto = "AndysMotors-Observabilidad", Plataforma = "transversal", Sucursal = "Corporativo-Matriz" }
  tags_finops      = { CentroDeCostos = "CC-3010-FINANZAS", Responsable = "finops-andysmotors", Proyecto = "AndysMotors-Observabilidad", Plataforma = "transversal", Sucursal = "Corporativo-Matriz" }
  tags_agenda      = { CentroDeCostos = "CC-2040-COMERCIAL", Responsable = "equipo-agenda", Proyecto = "AndysMotors-Core", Plataforma = "agenda", Sucursal = "Corporativo-Matriz" }
  tags_crm         = { CentroDeCostos = "CC-2040-COMERCIAL", Responsable = "equipo-crm", Proyecto = "AndysMotors-Core", Plataforma = "crm", Sucursal = "Corporativo-Matriz" }
  tags_pagos       = { CentroDeCostos = "CC-3010-FINANZAS", Responsable = "equipo-pagos", Proyecto = "AndysMotors-Pagos", Plataforma = "pagos", Sucursal = "Corporativo-Matriz" }

  # Filtros métricos: cada patrón corresponde a un evento que el código de la plataforma
  # realmente emite cuando la falla está activa (verificado en demo/app/src).
  filtros = {
    AgendamientosDescartados = "{ $.mensaje = \"agendamiento descartado sin persistir\" }"                               # agenda.js: 201 sin guardar (agenda_silenciosa)
    OportunidadesHuerfanas   = "{ $.mensaje = \"oportunidad creada sin cliente asociado\" }"                             # crm.js: oportunidad sin dueño (crm_huerfano)
    PagosRechazados          = "{ $.servicio = \"pagos\" && $.mensaje = \"peticion atendida\" && $.status = 402 }"       # servidor.js: respuesta 402 (gateway_rechazos)
    PagosLentos              = "{ $.servicio = \"pagos\" && $.mensaje = \"peticion atendida\" && $.duracion_ms > 3000 }" # servidor.js: pago de más de 3 s (gateway_lento)
  }

  # Alarmas de negocio: misma lógica 2 de 3 períodos de 60 s, con aviso de falla y de recuperación.
  alarmas_negocio = {
    "AndysMotors-Agenda-Descartados-Critico" = {
      metrica = "AgendamientosDescartados", umbral = 1, tags = local.tags_agenda
      desc    = "Agenda confirma agendamientos que no guarda (agenda_silenciosa). Linea base 0; cada evento vale CLP 279.720."
    }
    "AndysMotors-CRM-Oportunidades-Huerfanas" = {
      metrica = "OportunidadesHuerfanas", umbral = 1, tags = local.tags_crm
      desc    = "Oportunidades creadas sin cliente asociado (crm_huerfano). Linea base 0; cada evento vale CLP 186.480."
    }
    "AndysMotors-Pagos-Rechazos-Anomalos" = {
      metrica = "PagosRechazados", umbral = var.umbral_pagos_rechazados, tags = local.tags_pagos
      desc    = "Rechazos 402 del proveedor por sobre la tasa normal del 4 % (gateway_rechazos)."
    }
    "AndysMotors-Pagos-Latencia-Proveedor" = {
      metrica = "PagosLentos", umbral = var.umbral_pagos_lentos, tags = local.tags_pagos
      desc    = "Pagos de mas de 3 s: el proveedor externo esta saturado (gateway_lento)."
    }
  }
}

# -----------------------------------------------------------------------------
# Amazon SNS: canal de notificación al soporte
# -----------------------------------------------------------------------------
resource "aws_sns_topic" "negocio" {
  name = "andys-alertas-negocio" # Fallas de agenda, CRM, pagos y de la propia cadena de logs
  tags = merge(local.tags_sns_negocio, { Name = "andys-alertas-negocio" })
}

resource "aws_sns_topic" "finops" {
  name = "andys-alertas-finops" # Control de gasto de la observabilidad
  tags = merge(local.tags_finops, { Name = "andys-alertas-finops" })
}

resource "aws_sns_topic_subscription" "negocio_email" {
  topic_arn = aws_sns_topic.negocio.arn
  protocol  = "email"         # Requiere confirmar el enlace que llega al correo antes de simular
  endpoint  = var.alert_email # Soporte: h.cuellar@duocuc.cl
}

resource "aws_sns_topic_subscription" "finops_email" {
  topic_arn = aws_sns_topic.finops.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# -----------------------------------------------------------------------------
# Filtros métricos: convierten eventos de log en métricas personalizadas de negocio
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_log_metric_filter" "negocio" {
  for_each       = local.filtros
  name           = each.key                                  # Mismo nombre que la métrica para trazarla fácilmente
  pattern        = each.value                                # Patrón JSON sobre los campos del log estructurado
  log_group_name = aws_cloudwatch_log_group.plataformas.name # Solo cuenta eventos que lleguen después de crearlo

  metric_transformation {
    name          = each.key         # Nombre de la métrica en CloudWatch
    namespace     = local.ns_negocio # AndysMotors/Negocio
    value         = "1"              # Cada evento que calza suma 1
    default_value = "0"              # Publica 0 en minutos sin coincidencias: permite volver a OK sin INSUFFICIENT_DATA
    unit          = "Count"          # Conteo de eventos
    # Sin dimensiones: AWS no permite default_value junto con dimensiones; el desglose por sucursal se hace en Logs Insights
  }
}

# -----------------------------------------------------------------------------
# Alarmas de negocio (2 de 3 períodos de 60 s, acciones ALARM y OK)
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "negocio" {
  for_each            = local.alarmas_negocio
  alarm_name          = each.key
  alarm_description   = each.value.desc
  namespace           = local.ns_negocio
  metric_name         = each.value.metrica
  statistic           = "Sum" # Eventos por período
  period              = 60    # Resolución de 1 minuto
  evaluation_periods  = 3     # N: se miran los últimos 3 minutos
  datapoints_to_alarm = 2     # M: basta con 2 minutos en falla (evita alarmas por un pico aislado)
  threshold           = each.value.umbral
  comparison_operator = "GreaterThanOrEqualToThreshold" # Sum >= umbral
  treat_missing_data  = "notBreaching"                  # Sin datos no se considera falla (la ausencia de logs la vigila otra alarma)
  alarm_actions       = [aws_sns_topic.negocio.arn]     # Aviso al entrar en ALARM
  ok_actions          = [aws_sns_topic.negocio.arn]     # Aviso de recuperación al volver a OK
  tags                = merge(each.value.tags, { Name = each.key })

  depends_on = [aws_cloudwatch_log_metric_filter.negocio] # La métrica debe existir antes de evaluarla
}

# -----------------------------------------------------------------------------
# Latido de la cadena: si dejan de llegar logs, las alarmas de negocio quedarían ciegas
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "logs_sin_ingesta" {
  alarm_name          = "AndysMotors-Logs-Sin-Ingesta"
  alarm_description   = "No llegan eventos al Log Group: CloudWatch Agent o plataformas detenidas. Sin esta alarma, las alarmas de negocio quedarian en silencio."
  namespace           = "AWS/Logs"                                                   # Métricas nativas de CloudWatch Logs
  metric_name         = "IncomingLogEvents"                                          # Eventos recibidos por el grupo
  dimensions          = { LogGroupName = aws_cloudwatch_log_group.plataformas.name } # Solo el grupo del caso
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 3
  datapoints_to_alarm = 3 # 3 minutos seguidos sin eventos
  threshold           = 1
  comparison_operator = "LessThanThreshold" # Menos de 1 evento por minuto
  treat_missing_data  = "breaching"         # Aquí la ausencia de datos SÍ es la falla
  alarm_actions       = [aws_sns_topic.negocio.arn]
  ok_actions          = [aws_sns_topic.negocio.arn]
  tags                = merge(local.tags_logs, { Name = "AndysMotors-Logs-Sin-Ingesta" })
}

# -----------------------------------------------------------------------------
# Alarma FinOps: ingesta de logs, el costo variable dominante de la observabilidad
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "finops_ingesta" {
  alarm_name          = "AndysMotors-FinOps-Ingesta-Logs"
  alarm_description   = "Ingesta al Log Group sobre el doble de la linea base medida (USD 0,50 por GB ingerido)."
  namespace           = "AWS/Logs"
  metric_name         = "IncomingBytes" # Bytes ingeridos (base del cobro de ingesta)
  dimensions          = { LogGroupName = aws_cloudwatch_log_group.plataformas.name }
  statistic           = "Sum"
  period              = 300 # Ventanas de 5 minutos: el gasto no requiere reacción al minuto
  evaluation_periods  = 3
  datapoints_to_alarm = 2 # 2 de 3 ventanas sobre el umbral
  threshold           = var.umbral_ingesta_bytes_5min
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.finops.arn]
  ok_actions          = [aws_sns_topic.finops.arn]
  tags                = merge(local.tags_finops, { Name = "AndysMotors-FinOps-Ingesta-Logs" })
}

# -----------------------------------------------------------------------------
# Dashboard unificado del incidente (los dashboards de CloudWatch no admiten etiquetas)
# -----------------------------------------------------------------------------
locals {
  lg     = aws_cloudwatch_log_group.plataformas.name
  fuente = "SOURCE '${aws_cloudwatch_log_group.plataformas.name}'"
  # Widget de métrica de negocio con línea de umbral
  w_metrica = { for k, v in local.alarmas_negocio : v.metrica => {
    umbral = v.umbral
    titulo = k
  } }
}

resource "aws_cloudwatch_dashboard" "unificado" {
  dashboard_name = "AndysMotors-Incidente-Unificado"
  dashboard_body = jsonencode({
    widgets = concat(
      [
        {
          type       = "text", x = 0, y = 0, width = 24, height = 2
          properties = { markdown = "# Andys Motors · INC-2026-1114 — Dashboard unificado\nLogs de las 6 plataformas en **${local.lg}** (retención ${var.log_retention_days} días) → filtros métricos **${local.ns_negocio}** → alarmas 2 de 3 → SNS. Fuente de horas: bitácora de `simular_incidente.py`." }
        },
        {
          type = "alarm", x = 0, y = 2, width = 24, height = 3
          properties = {
            title  = "Estado de las alarmas (OK / ALARM)"
            alarms = concat([for a in aws_cloudwatch_metric_alarm.negocio : a.arn], [aws_cloudwatch_metric_alarm.logs_sin_ingesta.arn, aws_cloudwatch_metric_alarm.finops_ingesta.arn])
            sortBy = "stateUpdatedTimestamp"
          }
        }
      ],
      # Fila de métricas personalizadas de negocio (una por filtro), con su umbral dibujado
      [for i, m in ["AgendamientosDescartados", "OportunidadesHuerfanas", "PagosRechazados", "PagosLentos"] : {
        type = "metric", x = i * 6, y = 5, width = 6, height = 6
        properties = {
          title       = "${m} (eventos/min)"
          region      = var.region
          view        = "timeSeries"
          stat        = "Sum"
          period      = 60
          metrics     = [[local.ns_negocio, m, { label = m }]]
          annotations = { horizontal = [{ label = "Umbral de alarma", value = local.w_metrica[m].umbral, color = "#d62728" }] }
          yAxis       = { left = { min = 0, label = "eventos por minuto", showUnits = false } }
        }
      }],
      [
        {
          type = "log", x = 0, y = 11, width = 8, height = 6
          properties = {
            title  = "Agendamientos descartados por sucursal (Logs Insights)"
            region = var.region
            view   = "bar"
            query  = "${local.fuente} | filter mensaje = \"agendamiento descartado sin persistir\" | stats count(*) as descartados by sucursal | sort descartados desc"
          }
        },
        {
          type = "log", x = 8, y = 11, width = 8, height = 6
          properties = {
            title  = "Latencia p95 por plataforma (ms, Logs Insights)"
            region = var.region
            view   = "table"
            query  = "${local.fuente} | filter mensaje = \"peticion atendida\" | stats pct(duracion_ms, 95) as p95_ms, avg(duracion_ms) as promedio_ms, count(*) as peticiones by servicio | sort p95_ms desc"
          }
        },
        {
          type = "log", x = 16, y = 11, width = 8, height = 6
          properties = {
            title  = "Eventos warn/error por plataforma y minuto"
            region = var.region
            view   = "timeSeries"
            query  = "${local.fuente} | filter nivel in [\"warn\", \"error\"] and mensaje != \"escenario de falla modificado\" | stats count(*) as eventos by bin(1m), servicio"
          }
        },
        {
          type = "log", x = 0, y = 17, width = 24, height = 6
          properties = {
            title  = "Trazabilidad reciente: eventos de negocio y errores con request_id"
            region = var.region
            view   = "table"
            query  = "${local.fuente} | fields @timestamp, servicio, nivel, sucursal, status, duracion_ms, request_id, mensaje | filter nivel in [\"warn\", \"error\"] and mensaje != \"escenario de falla modificado\" | sort @timestamp desc | limit 25"
          }
        },
        {
          type = "metric", x = 0, y = 23, width = 12, height = 6
          properties = {
            title  = "Infraestructura EC2: CPU (%) y red (bytes)"
            region = var.region
            view   = "timeSeries"
            period = 60
            metrics = [
              ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.eft.id, { stat = "Average", label = "CPU %" }],
              ["AWS/EC2", "NetworkIn", "InstanceId", aws_instance.eft.id, { stat = "Sum", yAxis = "right", label = "Red entrada" }],
              ["AWS/EC2", "NetworkOut", "InstanceId", aws_instance.eft.id, { stat = "Sum", yAxis = "right", label = "Red salida" }]
            ]
            annotations = { horizontal = [{ label = "Única alarma previa al incidente: CPU 80 %", value = 80 }] }
          }
        },
        {
          type = "metric", x = 12, y = 23, width = 12, height = 6
          properties = {
            title  = "FinOps: ingesta de logs medida y costo estimado (USD 0,50/GB)"
            region = var.region
            view   = "timeSeries"
            period = 300
            metrics = [
              ["AWS/Logs", "IncomingBytes", "LogGroupName", local.lg, { id = "m1", stat = "Sum", label = "Bytes ingeridos (5 min)" }],
              [{ expression = "m1 / 1000000000 * 0.5", id = "e1", label = "Costo de ingesta USD (5 min)", yAxis = "right" }]
            ]
          }
        }
      ]
    )
  })
}

# -----------------------------------------------------------------------------
# Salidas de la capa de alertas
# -----------------------------------------------------------------------------
output "dashboard_url" {
  description = "Dashboard unificado en la consola de CloudWatch"
  value       = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.unificado.dashboard_name}"
}

output "alarmas" {
  description = "Alarmas creadas"
  value       = concat(keys(local.alarmas_negocio), [aws_cloudwatch_metric_alarm.logs_sin_ingesta.alarm_name, aws_cloudwatch_metric_alarm.finops_ingesta.alarm_name])
}

# -----------------------------------------------------------------------------
# AWS Budgets: control complementario a la alarma de ingesta (cubre EC2, EBS y todo lo demás)
# -----------------------------------------------------------------------------
resource "aws_budgets_budget" "observabilidad" {
  name         = "AndysMotors-Observabilidad-Mensual"
  budget_type  = "COST" # Presupuesto en dólares, no en unidades de uso
  limit_amount = "40"   # Escenario B proyectado ≈ USD 34/mes + holgura del 15 %
  limit_unit   = "USD"
  time_unit    = "MONTHLY" # Se reinicia cada mes calendario

  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80 # Aviso temprano al 80 % del presupuesto
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"                   # Sobre el gasto real ya incurrido
    subscriber_sns_topic_arns = [aws_sns_topic.finops.arn] # Vía SNS: el laboratorio deniega crear contactos de correo directos en Budgets
  }

  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 100 # El pronóstico de fin de mes supera el presupuesto
    threshold_type            = "PERCENTAGE"
    notification_type         = "FORECASTED"
    subscriber_sns_topic_arns = [aws_sns_topic.finops.arn] # Vía SNS: el laboratorio deniega crear contactos de correo directos en Budgets
  }

  tags = merge(local.tags_finops, { Name = "AndysMotors-Observabilidad-Mensual" })

  depends_on = [aws_sns_topic_policy.finops_budgets] # La política debe existir antes de crear las notificaciones
}

# Permite que AWS Budgets publique en el tópico FinOps (y conserva el acceso del dueño de la cuenta)
data "aws_caller_identity" "actual" {}

resource "aws_sns_topic_policy" "finops_budgets" {
  arn = aws_sns_topic.finops.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DuenoDeLaCuenta"
        Effect    = "Allow"
        Principal = { AWS = "*" }
        Action    = ["SNS:Publish", "SNS:Subscribe", "SNS:GetTopicAttributes", "SNS:SetTopicAttributes", "SNS:ListSubscriptionsByTopic"]
        Resource  = aws_sns_topic.finops.arn
        Condition = { StringEquals = { "AWS:SourceOwner" = data.aws_caller_identity.actual.account_id } } # Solo la propia cuenta
      },
      {
        Sid       = "PublicarDesdeBudgets"
        Effect    = "Allow"
        Principal = { Service = "budgets.amazonaws.com" } # Servicio AWS Budgets
        Action    = "SNS:Publish"
        Resource  = aws_sns_topic.finops.arn
        Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.actual.account_id } } # Evita el problema del "confused deputy"
      }
    ]
  })
}
