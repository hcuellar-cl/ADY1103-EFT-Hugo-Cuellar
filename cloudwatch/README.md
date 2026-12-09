# CloudWatch: agente, filtros métricos, alarmas y dashboard unificado

## `cwagent-config.json`, línea por línea

JSON no admite comentarios, así que la explicación de cada clave va aquí. Terraform inyecta este archivo en la instancia (`terraform/bootstrap.sh.tftpl`) y el agente se inicia con `amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -s`.

| Clave | Valor | Por qué |
|---|---|---|
| `agent.run_as_user` | `root` | Los contenedores escriben `/var/log/andysmotors/*.log` como root; el agente debe poder leerlos. |
| `agent.logfile` | `/opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log` | Bitácora del propio agente, para diagnosticar envíos fallidos. |
| `logs.force_flush_interval` | `5` | Envía los eventos acumulados cada 5 s: la latencia de la cadena log → métrica queda en segundos y no limita el tiempo de detección. |
| `logs.logs_collected.files.collect_list[]` | 6 entradas | Una por plataforma (`web`, `stock`, `agenda`, `crm`, `pagos`, `gateway`). |
| `file_path` | `/var/log/andysmotors/<servicio>.log` | Archivo JSON que cada contenedor escribe en el volumen compartido con el host. |
| `log_group_name` | `/andysmotors/eft/plataformas` | Un solo grupo con retención de 14 días (lo crea Terraform, con etiquetas FinOps). |
| `log_stream_name` | `<servicio>-{instance_id}` | Un stream por plataforma; `{instance_id}` permite escalar a varias instancias sin mezclar orígenes. |
| *(sin `metrics_collected`)* | — | Decisión FinOps: CPU, memoria y disco del host ya los mide `node_exporter` sin costo; publicarlos además como métricas `CWAgent` costaría USD 0,30 por métrica al mes. |

## Filtros métricos → namespace `AndysMotors/Negocio`

| Métrica | Patrón | Evento de origen (código del caso) | Escenario |
|---|---|---|---|
| `AgendamientosDescartados` | `{ $.mensaje = "agendamiento descartado sin persistir" }` | `agenda.js`, nivel `warn` | `agenda_silenciosa` |
| `OportunidadesHuerfanas` | `{ $.mensaje = "oportunidad creada sin cliente asociado" }` | `crm.js`, nivel `warn` | `crm_huerfano` |
| `PagosRechazados` | `{ $.servicio = "pagos" && $.mensaje = "peticion atendida" && $.status = 402 }` | `servidor.js` (cada petición) | `gateway_rechazos` |
| `PagosLentos` | `{ $.servicio = "pagos" && $.mensaje = "peticion atendida" && $.duracion_ms > 3000 }` | `servidor.js` (cada petición) | `gateway_lento` |

Todos con `value = 1` y `default_value = 0`. Los patrones se probaron con `aws logs test-metric-filter` contra eventos reales del Log Group antes de la simulación. **No se usa** el evento `"escenario de falla modificado"`: es una señal de administración del laboratorio y no existiría en un incidente real.

## Consultas de Logs Insights (widgets del dashboard unificado)

```sql
-- Agendamientos descartados por sucursal (qué sucursales recibirán clientes con reservas inexistentes)
filter mensaje = "agendamiento descartado sin persistir"
| stats count(*) as descartados by sucursal
| sort descartados desc

-- Latencia p95 por plataforma, calculada desde los logs (contraste independiente de Prometheus)
filter mensaje = "peticion atendida"
| stats pct(duracion_ms, 95) as p95_ms, avg(duracion_ms) as promedio_ms, count(*) as peticiones by servicio
| sort p95_ms desc

-- Eventos warn/error por plataforma y minuto
filter nivel in ["warn", "error"] and mensaje != "escenario de falla modificado"
| stats count(*) as eventos by bin(1m), servicio

-- Trazabilidad: eventos de negocio y errores con su request_id
fields @timestamp, servicio, nivel, sucursal, status, duracion_ms, request_id, mensaje
| filter nivel in ["warn", "error"] and mensaje != "escenario de falla modificado"
| sort @timestamp desc
| limit 25
```

## Dashboard unificado `AndysMotors-Incidente-Unificado`

Definido como código en `terraform/cloudwatch.tf` (`aws_cloudwatch_dashboard.unificado`). La exportación de su definición está en `dashboard-unificado.json`. Filas: (1) contexto; (2) estado de las 6 alarmas; (3) las 4 métricas de negocio con su umbral dibujado; (4) Logs Insights por sucursal, p95 y eventos por minuto; (5) tabla de trazabilidad con `request_id`; (6) EC2 (CPU y red, con la línea del 80 %, la única alarma que existía antes del incidente) y FinOps (bytes ingeridos y costo estimado con Metric Math `m1 / 1e9 × 0,5`).

Los dashboards de CloudWatch **no admiten etiquetas** (la API `TagResource` no los incluye); se identifican por la convención de nombre `AndysMotors-*`.
