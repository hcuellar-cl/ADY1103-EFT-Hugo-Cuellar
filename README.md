# Plan de mejora de observabilidad — Andys Motors

**ADY1103 Monitoreo y Observabilidad · Evaluación Final Transversal · Hugo Cuellar**

Implementación de las acciones correctivas AC-1 a AC-7 del post-mortem «Sábado de agendas fantasma», validada en tiempo real con `simular_incidente.py` en AWS Academy Learner Lab (us-east-1).

## Declaración de Uso de Inteligencia Artificial

En cumplimiento con las instrucciones de la evaluación, se declara el uso de herramientas de Inteligencia Artificial generativa durante el desarrollo técnico y documental de este repositorio (9 de diciembre de 2026). Todas las decisiones de arquitectura, umbrales, validaciones sobre AWS Academy Learner Lab y resultados fueron supervisados y verificados por el autor.

### Herramientas utilizadas
* **Antigravity CLI (Google Gemini)**.

### Propósito específico del uso
* **Diseño e Infraestructura como Código:** revisión del plan técnico contra el código fuente del caso de estudio, generación comentada de plantillas Terraform (`terraform/`), stack Docker Compose (`monitoring/`), consultas PromQL y filtros métricos JSON en CloudWatch.
* **Asistencia y análisis:** apoyo en el despliegue y auditoría por CLI en AWS Learner Lab, medición de inventario real, cálculo reproducible de MTTD (`scripts/calcular_mttd.py`) y proyección FinOps (`costos/proyeccion_finops.py`).
* **Documentación y material de defensa:** estructuración y redacción técnica del `README.md`, generación de diagramas draw.io y armado de la presentación ejecutiva.

### Prompts representativos utilizados
1. **Revisión del plan y salvaguardas técnicas:** *"Revisar el plan de implementación de la EFT para validar los filtros métricos, las consultas PromQL y la taxonomía de etiquetas FinOps."*
2. **Continuidad post-simulación:** *"Continuar el plan tras la simulación oficial."*

---

## Resumen ejecutivo

El 14 de noviembre de 2026, durante su campaña más importante del semestre, Andys Motors operó 4 h 38 min con cuatro fallas encadenadas sin que sonara una sola alarma. Lo detectó una sucursal, cuando llegaron clientes con reservas que no existían. El impacto directo fue de **CLP 154.843.440** (≈ USD 163.000). La causa raíz no fue una falla técnica aislada, sino una observabilidad diseñada desde la infraestructura (CPU, `/health`) y ciega a los resultados del negocio.

Este repositorio implementa y valida un plan que mide el negocio además de las máquinas: Prometheus y Grafana leen las métricas que las aplicaciones ya exponían; CloudWatch centraliza los logs de las seis plataformas, convierte los eventos críticos en métricas personalizadas y alerta al soporte por Amazon SNS; y un dashboard traduce cada falla a pesos perdidos por minuto.

| Indicador clave | Incidente `INC-2026-1114` (sin observabilidad) | Validación real EFT (9 dic 2026, 62 min ×6) |
|---|---|---|
| **MTTD (detección de Agenda)** | 188 min (3 h 08 min, por reclamo de sucursal) | **1,4 min reales** (9 min equiv. ×6; −99,3 % real / −95,2 % ×6) |
| **Cobertura de fallas** | 0 de 5 alertadas (CPU ≤ 46 %, `/health` 200) | **5 de 5 detectadas** (4 alarmas CloudWatch `1,4–2,6 min` + p95 Grafana) |
| **Costo anual proyectado (Esc. C)** | Sin línea base (riesgo *Never Expire*: USD 7.063/año) | **USD 312,51/año** (USD 26,04/mes · CLP 296.889/año) |
| **Punto de equilibrio / ROI** | Pérdida directa: CLP 154.843.440 (CLP 556.991/min) | **0,53 min (~32 s)** de incidente · **ROI 29.185 %** (293 : 1) |

**Recomendación:** aprobar el paso a producción del escenario C (nodo de monitoreo dedicado, retención de 14 días con archivo en S3 Glacier), con dueños de alarma por dominio y las medidas de proceso AC-8 a AC-10. Su costo anual equivale a menos de un minuto del incidente.

---

## Índice

1. [Introducción](#1-introducción)
2. [Planteamiento del problema](#2-planteamiento-del-problema)
3. [Objetivos de la observabilidad](#3-objetivos-de-la-observabilidad)
4. [Desarrollo de la solución](#4-desarrollo-de-la-solución)
   - [4.1 Arquitectura integral](#41-arquitectura-integral)
   - [4.2 Umbrales fundamentados en SLA y SLO](#42-umbrales-fundamentados-en-sla-y-slo)
   - [4.3 Métricas de infraestructura: exporters, Prometheus y PromQL](#43-métricas-de-infraestructura-exporters-prometheus-y-promql)
   - [4.4 Instrumentación y logs en CloudWatch](#44-instrumentación-y-logs-en-cloudwatch)
   - [4.5 Alarmas y notificaciones](#45-alarmas-y-notificaciones)
   - [4.6 Estrategia FinOps](#46-estrategia-finops)
   - [4.7 Evidencias dinámicas: los tres dashboards frente al incidente](#47-evidencias-dinámicas-los-tres-dashboards-frente-al-incidente)
5. [Conclusiones y recomendación ejecutiva](#5-conclusiones-y-recomendación-ejecutiva)
6. [Referencias](#6-referencias)
7. [Mapa del repositorio y reproducción](#7-mapa-del-repositorio-y-reproducción)

---

## 1. Introducción

Andys Motors vende vehículos nuevos y usados en cinco sucursales: Santiago Centro, Providencia, Maipú, Concepción y Viña del Mar. Su sitio web no cierra ventas: permite consultar el catálogo y el stock, solicitar contacto y **agendar visitas**. La venta la concreta un ejecutivo en el **CRM**, y la reserva o el pie se cobran en la plataforma de **Pagos**, que depende de un **proveedor externo** de autorizaciones. En un negocio de ticket alto (CLP 14,8 millones promedio y margen del 9 %), cada agendamiento perdido vale CLP 279.720 en ventas esperadas, y una caída en horario comercial no es solo un problema técnico: es ingreso que se pierde mientras ocurre.

La observabilidad combina cuatro tipos de monitoreo complementarios:

| Tipo | Qué responde | Productos de mercado | En esta solución |
|---|---|---|---|
| Infraestructura | ¿Tienen recursos las máquinas? | CloudWatch (métricas EC2), node_exporter, Zabbix | `node_exporter` + Prometheus; métricas nativas de EC2 |
| Aplicación y rendimiento | ¿Responden bien los servicios? (RED: tasa, errores, duración) | Prometheus + `prom-client`, Datadog APM, New Relic | Métricas `/metrics` de las 6 plataformas; p95 por servicio y por dependencia |
| Logs | ¿Qué pasó exactamente y a quién? | CloudWatch Logs, Grafana Loki, Elastic, Splunk | CloudWatch Agent → Logs Insights, filtros métricos y alarmas |
| Costos | ¿Cuánto cuesta observar y cuánto se pierde? | Cost Explorer, AWS Budgets, `AWS/Usage` | Etiquetado FinOps, AWS Budget, dashboard de Costos y Pérdidas, modelo a 12 meses |

Este trabajo da continuidad a las evaluaciones anteriores del caso: los niveles de servicio de la EP1, el stack Prometheus/Grafana de la EP2, la centralización de logs y alarmas de la EP3 y la taxonomía FinOps de la EP4, que el post-mortem reconoce como aprobados, pero no implementados en producción al momento del incidente.

---

## 2. Planteamiento del problema

### 2.1 El incidente INC-2026-1114

| Hora (CLT) | Evento | Escenario simulado |
|---|---|---|
| 10:12 | Agenda 2.3.0 responde `201 Created` en ~30 ms **sin guardar** el agendamiento | `agenda_silenciosa` |
| 10:30 | Correo masivo de la campaña: el tráfico sube ~2,5 veces | tráfico de campaña |
| 11:05 | Reporte de Marketing sin índice en la base primaria: +300 a 900 ms por consulta | `db_lenta` |
| 11:40 | El proveedor de pagos pasa de ~250 ms a 3–8 s por autorización | `gateway_lento` |
| 12:10 | Se desactiva la vinculación cliente-oportunidad del CRM | `crm_huerfano` |
| 12:30 | El antifraude del proveedor rechaza cerca del 45 % de los pagos (lo normal es 4 %) | `gateway_rechazos` |
| 13:20 | **Detección** por reclamo de la sucursal Maipú (9 clientes sin reserva) | — |
| 13:50–14:50 | Mitigaciones y *rollback* de Agenda | OFF en el mismo orden |

**Ceguera técnica.** Durante todo el incidente los indicadores técnicos estuvieron en verde: la CPU de EC2 no superó el 46 %, los *health checks* respondieron `200` y HAProxy no registró caídas. Las señales existían, pero nadie las recolectaba: `agendamientos_confirmados_total` se quedó plana desde las 10:12 mientras `agendamientos_solicitados_total` subía, y los logs registraban cada `"agendamiento descartado sin persistir"` con su sucursal en un archivo local que nadie leía.

**Causa raíz (5 porqués, resumida).** Agenda respondió `201` sin escribir en la base porque la persistencia asíncrona se activó sin su consumidor; pasó a producción porque las pruebas validaban el código HTTP y no el registro; no se detectó en minutos porque **no existía ninguna métrica ni alarma de negocio** que comparara solicitados con confirmados. Las fallas técnicas eran inevitables. Que duraran casi cinco horas, no.

### 2.2 Acuerdos e indicadores de nivel de servicio afectados

| SLI | Definición | SLO corporativo | SLA corporativo | Definido en la EP1 | Observado en el incidente | Resultado |
|---|---|---|---|---|---|---|
| Disponibilidad técnica | Respuestas no-5xx ÷ totales | ≥ 99,5 % | ≥ 99,0 % | SLO 99,50 % / SLA 99,00 % | 98,6 % (Pagos 85,9 %) | **Incumplido** (SLO y SLA) |
| Latencia p95 | Percentil 95 del tiempo de respuesta | ≤ 2 s | ≤ 3 s | **≤ 800 ms** (más estricto) | Web 1,9 s · **Pagos 7,4 s** | Web al límite (incumple la EP1); Pagos incumplido |
| Éxito de negocio (Agenda) | Confirmados en BD ÷ solicitados | ≥ 99 % | ≥ 98 % | SLO 98 % / SLA 95 % | **0 %** entre 10:12 y 14:50 | **Incumplido** |

El presupuesto de error mensual de los tres SLO se consumió en un solo día. En los dashboards se usa la referencia corporativa para el semáforo (amarillo = bajo el SLO, rojo = bajo el SLA) y se conserva el p95 de 800 ms de la EP1 como **alerta temprana interna**: es justamente el umbral que detecta `db_lenta`, que no alcanza a cruzar los 2 s.

### 2.3 Impacto económico (post-mortem §4)

| Concepto | Cálculo | CLP |
|---|---|---|
| Agendamientos perdidos | (486 − 214 recuperados) × 279.720 | 76.083.840 |
| Oportunidades sin recontacto | 40 % de 163 = 65 × 186.480 | 12.121.200 |
| Reservas perdidas por pagos | (229 − 16 esperables) × 22 % = 47 × 1.132.200 | 53.213.400 |
| Costos operativos | Sala de crisis + call center + compensaciones | 13.425.000 |
| **Total** | | **154.843.440** |

Equivale a **CLP 556.991 por minuto** de incidente (154.843.440 ÷ 278 min). Nadie pudo responder en tiempo real cuánto se perdía, y el ticket de pagos se trató durante una hora como un P3.

### 2.4 Comportamiento anómalo reproducido

El script `simular_incidente.py` del docente reproduce la misma línea de tiempo con el reloj acelerado ×6 (1 minuto real = 6 minutos del incidente) y deja una bitácora CSV con la hora real de cada evento. La corrida oficial se ejecutó el **9 de diciembre de 2026 desde las 17:21:56 UTC** (14:21:56 en Chile), durante unos 62 minutos reales; la columna `hora_real_local` de la bitácora también está en UTC, la zona horaria de la instancia. Cada escenario altera señales distintas, lo que determina qué debe vigilar cada dashboard y cada alarma:

| Escenario | Señal técnica | Señal de negocio |
|---|---|---|
| `agenda_silenciosa` | **Ninguna** (201, rápido, sin errores) | Confirmados planos mientras los solicitados suben |
| `db_lenta` | Sube el p95 de stock, agenda, CRM y pagos | Menos peticiones completadas |
| `gateway_lento` | Sube el p95 del proveedor y de pagos; la CPU no cambia | Menos pagos por minuto |
| `gateway_rechazos` | Más respuestas 402 | Rechazos de pagos y autorizaciones se disparan |
| `crm_huerfano` | **Ninguna** | Oportunidades vinculadas dejan de seguir a las creadas |

Dos de las cinco fallas son invisibles para cualquier monitoreo de infraestructura. Esa es la brecha que este plan cierra.

---

## 3. Objetivos de la observabilidad

**Objetivo general.** Que, si el incidente se repite, cada falla se detecte en minutos, se notifique automáticamente al soporte y se pueda medir en pesos cuánto se está perdiendo, con un costo de observación que la gerencia pueda justificar.

| Acción | Objetivo específico | Meta verificable |
|---|---|---|
| AC-1 | Dashboard de Infraestructura con métricas del host y RED por plataforma, con semáforo según los SLO | 9/9 targets `UP`; p95 por plataforma y por dependencia |
| AC-2 | Dashboard de Negocio en lenguaje ejecutivo | Solicitados vs. confirmados, oportunidades, pagos por resultado |
| AC-3 | Dashboard de Costos y Pérdidas en CLP en tiempo real, junto al costo de observar | Pérdida por vector con los parámetros §4.2 |
| AC-4 | Logs de las seis plataformas centralizados y dashboard unificado | 6 streams, retención 14 días, Logs Insights |
| AC-5 | Alarma sobre métrica personalizada de negocio con aviso SNS | Detección en minutos, acciones ALARM y OK, correo recibido |
| AC-6 | Etiquetado FinOps de todos los recursos | 6 claves, valores por dominio, 0 recursos sin etiquetar |
| AC-7 | Proyección financiera de 12 meses frente a las pérdidas | Punto de equilibrio, ROI y sensibilidad |

Las acciones AC-8 (prohibir despliegues en días de campaña), AC-9 (réplica de lectura para los reportes) y AC-10 (pruebas que verifiquen la persistencia) son medidas de proceso y desarrollo: se recomiendan en las conclusiones, pero quedan fuera del encargo técnico.

---

## 4. Desarrollo de la solución

### 4.1 Arquitectura integral

![Arquitectura de observabilidad de Andys Motors](diagramas/Diagrama_1_Arquitectura_Observabilidad_aws.png)

*Figura 1. Arquitectura implementada (fuente editable: `diagramas/Diagrama_1_Arquitectura_Observabilidad_aws.xml`).*

**Decisiones y su justificación:**

1. **Arquitectura híbrida, open source + AWS administrado.** Prometheus recolecta por *pull* las métricas que las plataformas ya exponían (el post-mortem indica que «nadie las recolectaba») y Grafana las presenta a cada audiencia. CloudWatch aporta lo que el stack autogestionado no entrega sin operarlo: logs centralizados con retención administrada, conversión de eventos en métricas, alarmas evaluadas **fuera** de la instancia y notificación por SNS. No hay redundancia: cada lado cubre un pilar distinto, y la alarma sigue funcionando aunque la EC2 caiga.
2. **Una sola EC2 `t3.medium`.** El caso son 8 contenedores y el stack suma 3; con 4 GiB de RAM la memoria se mantiene holgada (ver dashboard de Infraestructura), mientras que una `t3.small` se queda sin memoria durante la simulación. Es un **piloto**: la proyección financiera costea también el diseño productivo con el monitoreo separado (escenario C).
3. **Red Docker del caso (`demo_andys`).** Dentro de un contenedor, `localhost` es el propio contenedor. Prometheus y Grafana se unen a la red del caso y llegan a cada plataforma por su nombre de servicio (`agenda-api:8083`), sin publicar los puertos 8081–8086 a Internet.
4. **`node_exporter` en la red del host** (`network_mode: host`, `pid: host`, raíz montada en solo lectura): así mide la CPU, la memoria, el disco y la red reales de la EC2 y no los del contenedor. Prometheus lo alcanza por `host.docker.internal:9100`.
5. **Infraestructura como código.** Todo AWS se crea con Terraform comentado (`terraform/`) y el stack con Docker Compose (`monitoring/`); los dashboards de Grafana se generan desde código (`scripts/generar_dashboards.py`).
6. **Seguridad.** El Security Group solo admite la IP /32 del estudiante en los puertos de administración; la instancia usa el rol del laboratorio vía IMDSv2 (salto 2 para que Grafana, en contenedor, lea CloudWatch); los secretos del caso se generan en la propia instancia y no salen de ella.

**Alternativas evaluadas:**

| Alternativa | Ventaja | Por qué no en este piloto |
|---|---|---|
| Grafana Loki para logs | Almacenamiento barato (indexa solo etiquetas) | Habría que operarlo y respaldarlo; el encargo pide CloudWatch, que ya entrega retención, filtros y alarmas administrados |
| OpenTelemetry (Collector + OTLP) | Estándar abierto, agrega trazas | Las aplicaciones ya exponen `prom-client` y logs JSON con `request_id`; queda como evolución |
| Amazon Managed Service for Prometheus / Managed Grafana | Sin operar servidores | Costo fijo adicional; razonable en producción |
| Datadog / New Relic | Plataforma completa SaaS | Cobro por host y por GB, y dependencia del proveedor |

### 4.2 Umbrales fundamentados en SLA y SLO

En el rubro automotriz, una venta es escasa y de alto valor: un agendamiento perdido el día de la feria es un cliente que llega a una sucursal donde no lo esperan, con daño reputacional además del margen. Por eso la tolerancia a fallas de negocio es **cero** (cualquier agendamiento descartado alerta), mientras que en las métricas técnicas se tolera variación normal y se alerta solo cuando se compromete el SLO.

| Señal | Verde | Amarillo | Rojo / alarma | Fundamento |
|---|---|---|---|---|
| Éxito de agenda | ≥ 99 % | 98–99 % | < 98 % | SLO 99 % y SLA 98 % del post-mortem |
| Agendamientos descartados | 0 | — | ≥ 1/min en 2 de 3 min | Línea base medida = 0; cada uno vale CLP 279.720 |
| Oportunidades sin cliente | 0 % | 1–5 % | ≥ 1/min en 2 de 3 min | Línea base = 0; cada una vale CLP 186.480 |
| Latencia p95 por plataforma | < 0,8 s | 0,8–2 s (alerta temprana EP1) | ≥ 2 s SLO · ≥ 3 s SLA | SLO/SLA corporativos + umbral preventivo de la EP1 |
| Pagos rechazados | ≤ 4 % | 4–10 % | > 10 %; alarma ≥ 15/min en 2 de 3 min | 4 % es la tasa normal del proveedor; umbral calibrado con la línea base medida |
| Pagos lentos (> 3 s) | 0 | — | ≥ 5/min en 2 de 3 min | Proveedor sano: 80–400 ms |
| CPU / RAM / disco del host | < 70 % | 70–85 % | ≥ 85 % | Margen para absorber el pico de campaña (×2,5) |

**¿Por qué «2 de 3» períodos de 60 s?** Una regla 1 de 1 produce *flapping* y puede quedar en ALARM permanente al escalar el tráfico. Con 2 de 3, un pico aislado no despierta a nadie, pero una falla sostenida se confirma en dos minutos. Junto con `default_value = 0` en los filtros métricos, la alarma vuelve sola a `OK` cuando la falla termina, y avisa también la recuperación.

**Calibración con datos medidos, no supuestos.** La línea base se midió con Logs Insights (`scripts/medir_linea_base.sh`, resultados en `costos/linea_base_medida.txt`) en los tramos sanos de la corrida oficial: **23 pagos/min** a 6 req/s y **50 pagos/min** con la campaña; rechazos 402 con media de 1,2/min (máximo 2) y 2,8/min (máximo 5), respectivamente; pagos lentos y agendamientos descartados: **0**. El umbral inicial de rechazos (8/min) se subió a **15/min**: queda tres veces sobre el máximo normal de la campaña y bajo los ≈ 22/min que produce un 45 % de rechazo. La ingesta de logs medida fue de **1,1 MB cada 5 minutos** a 6 req/s, y el umbral FinOps se fijó en 4 MB/5 min (pico esperado de campaña × 1,5).

### 4.3 Métricas de infraestructura: exporters, Prometheus y PromQL

**Recolección.** `monitoring/prometheus.yml` define 9 *jobs* (uno por plataforma más HAProxy, `node_exporter` y el propio Prometheus) con etiquetas `capa`, `criticidad` y `dominio`, scrape de 15 s y retención de 15 días o 2 GB (rotación de la TSDB). Los logs locales rotan a diario con `logrotate` (`copytruncate`, porque Node.js mantiene el archivo abierto). La configuración se validó con `promtool check config`.

![Instancia EC2 y contenedores operativos](evidencias/capturas/01_ec2_instancia_y_sg.png)

*Figura 2. Instancia EC2 `andys-motors-eft` (`t3.medium`, `LabRole`, `IMDSv2 Required`) aprovisionada con Terraform.*

![Contenedores operativos en la instancia EC2](evidencias/capturas/02_docker_contenedores_ec2.png)

*Figura 3. Los 11 contenedores en ejecución: 8 servicios del caso de estudio más Prometheus, `node_exporter` y Grafana.*

![Targets en Prometheus 9 de 9 UP](evidencias/capturas/03_prometheus_targets_up.png)

*Figura 4. Prometheus (`Status > Target health`): objetivos en estado `UP` con sus etiquetas de capa, criticidad y dominio (los 9/9 targets `UP` simultáneos también se verifican en la fila superior del Dashboard 1 de Grafana, §4.7).*

**Consultas PromQL para aislar fallas** (detalle y justificación en [`queries/promql_consultas.md`](queries/promql_consultas.md)):

```promql
# 1) Saturación de CPU del host: descarta que la carga sea la causa
100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[2m])) * 100)

# 2) Latencia p95 por plataforma: db_lenta sube varias plataformas a la vez (dependencia común: la BD)
histogram_quantile(0.95, sum by (le, servicio) (rate(http_request_duration_seconds_bucket[2m])))

# 3) Latencia p95 del proveedor externo: aísla gateway_lento sin cambio de CPU
histogram_quantile(0.95, sum by (le) (rate(dependencia_request_duration_seconds_bucket{destino="gateway-externo"}[2m])))

# 4) Errores 5xx + rechazos 402 por plataforma: gateway_rechazos aparece solo en pagos
100 * sum by (servicio) (rate(http_requests_total{status_code=~"5..|402"}[2m]))
    / clamp_min(sum by (servicio) (rate(http_requests_total[2m])), 1e-6)
```

Están optimizadas así: agregan los *buckets* por `le` antes de calcular el percentil (promediar percentiles no es válido), agrupan solo por etiquetas de baja cardinalidad (`servicio`, `le`) y protegen las divisiones con `clamp_min`.

![PromQL saturación de CPU del host](evidencias/capturas/04_promql_cpu_ram.png)

*Figura 5. Consulta PromQL 1: saturación de CPU del host EC2 durante la simulación completa (`17:21–18:25Z`), confirmando que el cómputo no explica la caída.*

![PromQL latencia p95 por plataforma](evidencias/capturas/05_promql_latencia_p95_servicios.png)

*Figura 6. Consulta PromQL 2: p95 HTTP por plataforma; `db_lenta` eleva simultáneamente stock, agenda, CRM y web (~1–2 s), y `gateway_lento` lleva pagos y gateway sobre 9 s.*

![PromQL latencia p95 proveedor externo](evidencias/capturas/06_promql_latencia_gateway_externo.png)

*Figura 7. Consulta PromQL 3: p95 de `dependencia_request_duration_seconds_bucket{destino="gateway-externo"}` aislando con precisión `gateway_lento` (`17:48–18:12Z`).*

![PromQL tasa de errores 5xx y rechazos 402](evidencias/capturas/07_promql_tasa_errores_402_5xx.png)

*Figura 8. Consulta PromQL 4: tasa porcentual de respuestas `5xx` y `402` por servicio, aislando el salto de rechazos en `pagos` durante `gateway_rechazos` (`17:57–18:15Z`).*

### 4.4 Instrumentación y logs en CloudWatch

Las plataformas ya escriben un log JSON por línea (`ts`, `nivel`, `servicio`, `mensaje`, y según el evento `request_id`, `sucursal`, `status`, `duracion_ms`). El **CloudWatch Agent** (`cloudwatch/cwagent-config.json`, explicado clave por clave en [`cloudwatch/README.md`](cloudwatch/README.md)) envía los seis archivos al Log Group `/andysmotors/eft/plataformas`, con un stream por plataforma, cada 5 segundos y con retención de 14 días (un grupo que nunca expira es un hallazgo de costo). El agente no publica métricas del sistema operativo: `node_exporter` ya las entrega sin costo.

**Métricas personalizadas de negocio (filtros métricos, namespace `AndysMotors/Negocio`):**

| Métrica | Patrón sobre el log JSON | Detecta |
|---|---|---|
| `AgendamientosDescartados` | `{ $.mensaje = "agendamiento descartado sin persistir" }` | `agenda_silenciosa` |
| `OportunidadesHuerfanas` | `{ $.mensaje = "oportunidad creada sin cliente asociado" }` | `crm_huerfano` |
| `PagosRechazados` | `{ $.servicio = "pagos" && $.mensaje = "peticion atendida" && $.status = 402 }` | `gateway_rechazos` |
| `PagosLentos` | `{ $.servicio = "pagos" && $.mensaje = "peticion atendida" && $.duracion_ms > 3000 }` | `gateway_lento` |

Cada patrón corresponde a un evento que el código de la plataforma emite **cuando la falla está activa**, y se probó con `aws logs test-metric-filter` contra eventos reales antes de simular. Se descartó alarmar sobre `"el proveedor externo devolvio un error"`: en el código del proveedor ese error es un 1 % fijo que no cambia con ningún escenario, y el timeout de pagos (10 s) nunca se alcanza con demoras de 3–8 s, por lo que esa alarma no habría detectado el incidente. Tampoco se usa el evento `"escenario de falla modificado"`, propio de la administración del laboratorio.

**Dashboard unificado `AndysMotors-Incidente-Unificado`** (definido en `terraform/cloudwatch.tf`): estado de las 6 alarmas; las 4 métricas de negocio con su umbral; Logs Insights con descartados por sucursal, p95 por plataforma calculado desde los logs y eventos warn/error por minuto; una tabla de trazabilidad con `request_id`; métricas de EC2 (con la línea del 80 % de CPU, la única alarma que existía antes del incidente) y un widget FinOps con los bytes ingeridos y su costo estimado por Metric Math.

![Log Group y flujos de registro en CloudWatch](evidencias/capturas/11_cw_log_group_streams.png)

*Figura 9. Log Group `/andysmotors/eft/plataformas` con retención de 14 días (2 semanas), 4 filtros métricos y los 6 flujos por plataforma.*

![Dashboard unificado en Amazon CloudWatch](evidencias/capturas/14_cw_dashboard_unificado.png)

*Figura 10. Dashboard unificado `AndysMotors-Incidente-Unificado` (`17:20–18:25Z`): estado de alarmas, las 4 métricas de negocio superando sus umbrales y widgets de Logs Insights.*

**Trazabilidad de la métrica personalizada, del log al correo:**

![Trazabilidad de la métrica personalizada](diagramas/Diagrama_2_Trazabilidad_Metrica_CloudWatch_aws.png)

*Figura 2. Cadena verificable desde el evento JSON hasta la notificación.*

![Evento JSON crudo de agendamiento descartado](evidencias/capturas/12_cw_evento_json_descartado.png)

*Figura 11. Eventos JSON crudos `"agendamiento descartado sin persistir"` en el flujo `agenda-i-07332401d7212dd09` registrados desde las `17:33:58Z` (dos segundos después del despliegue defectuoso).*

![Filtros métricos configurados sobre el Log Group](evidencias/capturas/13_cw_filtros_metricos.png)

*Figura 12. Pestaña Filtros de métricas en CloudWatch Logs: los 4 filtros JSON que publican en `AndysMotors/Negocio` con `defaultValue = 0`.*

### 4.5 Alarmas y notificaciones

| Alarma | Métrica | Regla | Acciones | Etiquetas (CC · Responsable) |
|---|---|---|---|---|
| `AndysMotors-Agenda-Descartados-Critico` | `AgendamientosDescartados` | Sum ≥ 1 · 2 de 3 × 60 s | ALARM + OK → SNS negocio | CC-2040-COMERCIAL · equipo-agenda |
| `AndysMotors-CRM-Oportunidades-Huerfanas` | `OportunidadesHuerfanas` | Sum ≥ 1 · 2 de 3 × 60 s | ALARM + OK → SNS negocio | CC-2040-COMERCIAL · equipo-crm |
| `AndysMotors-Pagos-Rechazos-Anomalos` | `PagosRechazados` | Sum ≥ 15 · 2 de 3 × 60 s | ALARM + OK → SNS negocio | CC-3010-FINANZAS · equipo-pagos |
| `AndysMotors-Pagos-Latencia-Proveedor` | `PagosLentos` | Sum ≥ 5 · 2 de 3 × 60 s | ALARM + OK → SNS negocio | CC-3010-FINANZAS · equipo-pagos |
| `AndysMotors-Logs-Sin-Ingesta` | `AWS/Logs IncomingLogEvents` | < 1 · 3 de 3 × 60 s · datos faltantes = falla | ALARM + OK → SNS negocio | CC-1020-TI · sre-andysmotors |
| `AndysMotors-FinOps-Ingesta-Logs` | `AWS/Logs IncomingBytes` | > 4 MB · 2 de 3 × 300 s | ALARM + OK → SNS finops | CC-3010-FINANZAS · finops-andysmotors |

La alarma `Logs-Sin-Ingesta` protege la propia cadena: las alarmas de negocio tratan la ausencia de datos como «sin falla»; si el agente se cayera, quedarían en silencio y el sistema volvería a la ceguera del post-mortem.

**Validación previa (prueba controlada).** Antes de la corrida oficial se encendió `agenda_silenciosa` por 3,5 minutos: ON 17:15:11 → ALARM 17:17:22 → OFF 17:18:46 → OK 17:21:22 UTC, con correo de falla y de recuperación. Esto confirmó la cadena completa antes de la corrida oficial.

**Resultados de la corrida oficial: tiempo de detección por falla** (`scripts/calcular_mttd.py`, que cruza la bitácora con el historial real de alarmas):

| Falla | ON (UTC, bitácora) | Alarma | ALARM (UTC) | OFF (UTC) | OK (UTC) | MTTD real | Equivalente ×6 |
|---|---|---|---|---|---|---:|---:|
| `agenda_silenciosa` | 17:33:56 | `AndysMotors-Agenda-Descartados-Critico` | 17:35:22 | 18:20:17 | 18:23:22 | **1,4 min** | **9 min** |
| `crm_huerfano` | 17:53:36 | `AndysMotors-CRM-Oportunidades-Huerfanas` | 17:55:23 | 18:17:46 | 18:20:23 | **1,8 min** | **11 min** |
| `gateway_lento` | 17:48:36 | `AndysMotors-Pagos-Latencia-Proveedor` | 17:50:39 | 18:12:47 | 18:15:39 | **2,1 min** | **12 min** |
| `gateway_rechazos` | 17:56:57 | `AndysMotors-Pagos-Rechazos-Anomalos` | 17:59:32 | 18:15:16 | 18:17:32 | **2,6 min** | **16 min** |
| `db_lenta` | 17:42:47 | Grafana p95 > 0,8 s (alerta temprana EP1) | ver §4.7 | 18:10:16 | — | — | — |

*Referencia: el MTTD histórico del post-mortem fue de **188 min (3 h 08 min)** sin alertas automáticas. Las cuatro alarmas de negocio redujeron el MTTD en **98,6 %–99,3 %** en tiempo real (**91,5 %–95,2 %** en la lectura conservadora ×6) y se recuperaron automáticamente a `OK` tras cada mitigación.*

![Alarma de agenda mostrando el cruce de umbral y banda ALARM](evidencias/capturas/15_cw_alarmas_estado_alarm.png)

*Figura 13. Curva de `AgendamientosDescartados` sobre el umbral (`≥ 1` en 2 de 3 min) y franja roja de estado `ALARM` entre `17:35` y `18:23 UTC`.*

![Historial de la alarma de agenda: OK a ALARM y ALARM a OK](evidencias/capturas/16_cw_alarma_agenda_historial.png)

*Figura 14. Historial de `AndysMotors-Agenda-Descartados-Critico` verificando ambas transiciones (`OK → ALARM` y `ALARM → OK`) y la ejecución de las acciones SNS.*

![Historial de la alarma de pagos rechazados](evidencias/capturas/16b_cw_alarmas_pagos_historial.png)

*Figura 15. Historial de `AndysMotors-Pagos-Rechazos-Anomalos` confirmando activación (`17:59:32Z`) y recuperación automática (`18:17:32Z`).*

![Suscripciones SNS confirmadas](evidencias/capturas/17_sns_suscripciones_confirmadas.png)

*Figura 16. Consola de Amazon SNS: suscripciones de `h.cuellar@duocuc.cl` a `andys-alertas-negocio` y `andys-alertas-finops` en estado `Confirmada`.*

![Correo SNS de activación ALARM](evidencias/capturas/18_email_sns_alarm.png)

*Figura 17. Correo real de alerta `OK -> ALARM` recibido a las `17:35:22 UTC` (`2 out of the last 3 datapoints`, ID de cuenta redactado).*

![Correo SNS de recuperación OK](evidencias/capturas/19_email_sns_ok.png)

*Figura 18. Correo real de recuperación `ALARM -> OK` recibido a las `18:23:22 UTC` tras el rollback de Agenda.*

![Cierre de la simulación oficial y tabla MTTD en terminal](evidencias/capturas/22c_terminal_simulacion_fin_y_mttd.png)

*Figura 19. Cierre de la corrida oficial de 61,7 minutos (`18:23:36Z`) y cálculo reproducible de MTTD (`scripts/calcular_mttd.py`).*

### 4.6 Estrategia FinOps

**Taxonomía (6 claves, versión 2 de la EP4).** `Entorno`, `Responsable`, `CentroDeCostos`, `Proyecto`, `Plataforma` y `Sucursal`, con listas cerradas. Cambios respecto de la EP4: `Sucursal` reemplaza `LasCondes` por `Concepcion` (coherente con el caso) y `Responsable` incorpora un dueño por dominio (`equipo-agenda`, `equipo-crm`, `secops-andysmotors`, `finops-andysmotors`), para que cada alarma tenga a quién escalar. `Entorno = Staging`, porque el entorno valida el plan reproduciendo el incidente; al promoverlo se usará `Produccion`.

| Recurso | CentroDeCostos | Responsable | Proyecto | Plataforma | Por qué |
|---|---|---|---|---|---|
| EC2, volumen EBS y ENI | CC-1020-TI | sre-andysmotors | Core | transversal | Infraestructura compartida; los recursos secundarios heredan para no dejar costo huérfano |
| Security Group | CC-1020-TI | secops-andysmotors | Core | transversal | El costo es de TI; el dueño operativo es seguridad |
| Log Group | CC-1020-TI | sre-andysmotors | Observabilidad | transversal | Principal costo variable de la observabilidad |
| Alarmas de agenda / CRM | CC-2040-COMERCIAL | equipo-agenda / equipo-crm | Core | agenda / crm | Protegen el ingreso comercial |
| Alarmas de pagos | CC-3010-FINANZAS | equipo-pagos | Pagos | pagos | Protegen la recaudación |
| SNS negocio | CC-2040-COMERCIAL | equipo-comercial | Observabilidad | transversal | Canal del soporte comercial |
| SNS finops, alarma de ingesta, Budget | CC-3010-FINANZAS | finops-andysmotors | Observabilidad | transversal | Control de gasto |

`Sucursal = Corporativo-Matriz` en todos los recursos, porque todos son compartidos: inventar una sucursal falsearía la imputación. El análisis por sucursal se hace donde está el dato, en la etiqueta `sucursal` de las métricas y en el campo `$.sucursal` de los logs. Los dashboards de CloudWatch no admiten etiquetas (limitación de la API de AWS); se identifican por la convención `AndysMotors-*`, y los dashboards de Grafana llevan la taxonomía en sus `tags`. Los filtros métricos y las suscripciones SNS tampoco son etiquetables.

**Auditoría por CLI** (`scripts/auditar_tags.sh`, salida en `costos/auditoria_tags.txt`): **24 recursos etiquetados y 0 con claves faltantes**. La auditoría también expone un hallazgo heredado: los recursos que siguen activos desde la EP4 (una instancia `t3.small`, 3 Log Groups —uno de ellos *Never Expire*—, 2 alarmas y 2 tópicos) llevan todos el mismo `CC-1020-TI / h-cuellar`, mientras que los de la EFT se distribuyen en tres centros de costos y seis responsables.

![Auditoría de etiquetas por CLI](evidencias/capturas/21_tags_auditoria_cli.png)

![Etiquetas FinOps en la consola EC2](evidencias/capturas/20_tags_ec2.png)

*Figura 20. Pestaña Etiquetas de la instancia EC2 `andys-motors-eft` mostrando las 6 claves obligatorias de la taxonomía FinOps (ID de cuenta redactado).*

**Lo que permitió el Learner Lab** (salidas reales en `costos/salidas_cli/intentos_billing.txt`):
- **Cost Explorer** responde, pero todo el gasto aparece en `CentroDeCostos$` (sin etiqueta), porque las etiquetas no están activadas como *Cost Allocation Tags*.
- **Activar las Cost Allocation Tags** está denegado («Linked account doesn't have access»): en producción lo hace la cuenta de administración de AWS Organizations y los datos aparecen en hasta 24 h.
- **AWS Budgets** sí se pudo crear (`AndysMotors-Observabilidad-Mensual`, USD 40/mes, avisos al 80 % real y al 100 % pronosticado). Como el laboratorio deniega crear contactos de correo directos en Budgets, las notificaciones se enviaron a través del tópico SNS `andys-alertas-finops`, con una política que solo admite a `budgets.amazonaws.com` de la propia cuenta.
- La **Price List API** está denegada; los precios se tomaron de las páginas oficiales de AWS (us-east-1).

**Inventario medido** (`scripts/medir_inventario_cw.sh` → `costos/inventario_medido.json`):

| Recurso / métrica medida (`17:21:00–18:25:00 UTC`, 1,067 h) | Valor real medido | Observación |
|---|---|---|
| Ingesta en `/andysmotors/eft/plataformas` (`IncomingBytes`) | **29,68 MB** (29.684.652 B) | Equivale a **27,83 MB/h** pico → **11,50 GB/mes** (13,78 h-pico/día × 30 d) |
| Eventos ingeridos (`IncomingLogEvents`) | **122.977 eventos** | Tamaño medio medido: **241,4 bytes/evento** JSON |
| Métricas personalizadas (`AndysMotors/Negocio`) | **4 métricas** | Sin dimensiones dinámicas (baja cardinalidad garantizada) |
| Alarmas activas EFT (`AndysMotors-*`) | **6 estándar** (todas en `OK`) | Más 2 alarmas y 3 Log Groups heredados de EP4 (incluye `/andysmotors/debug-legacy` en *Never Expire*, separado del piloto) |

**Proyección a 12 meses** (`costos/proyeccion_finops.py --verificar` → `costos/resumen_costos_12m.csv`):

| Escenario | Descripción técnica | Costo mensual (USD) | Costo anual (USD) | Costo anual (CLP) |
|---|---|---:|---:|---:|
| **A — Sin control (*Naive*)** | `DEBUG` (×3 vol.), *Never Expire* (78 meses-vol.), 720 métricas per-`InstanceId`, `PutMetricData` sin lotes | 588,61 | **7.063,33** | 6.710.164 |
| **B — Piloto EFT (medido)** | `1 × t3.medium` all-in-one, 11,50 GB/mes medidos, 14 d, 4 métricas, 6 alarmas, Grafana CloudWatch + Insights + Live Tail | 40,36 | **484,35** | 460.133 |
| **C — Producción optimizada** | `t3.small` dedicado monitoreo + 30 GB `gp3`, 14 d en caliente + archivo **S3 Glacier IR costeado completo** (78 meses-vol. + PUT + ciclo de vida), 4 métricas agregadas | 26,04 | **312,51** | **296.889** |

*El ahorro del escenario C frente al escenario A sin control alcanza un **95,6 %** (USD 6.750,82/año), evitando la explosión de costos por alta cardinalidad y retención perpetua.*

**Retención Never Expire.** Si cada mes se ingieren *V* GB y nada expira, el mes *k* almacena *k·V*. En un año se pagan:

$$\sum_{k=1}^{12} k \cdot V = 78\,V \ \text{GB-mes}$$

El escenario A lo modela así (y no como una sola foto mensual), y el escenario C costea completo el archivo en S3 Glacier Instant Retrieval: almacenamiento acumulado, solicitudes PUT y transiciones de ciclo de vida.

**Costo-beneficio.**

$$t_{\text{equilibrio}} = \frac{\text{costo anual de la observabilidad (CLP)}}{556.991\ \text{CLP/min}} \qquad \text{ROI} = \frac{\text{pérdida evitada} - \text{costo anual}}{\text{costo anual}}$$

| Vector de daño (`POST-MORTEM.md` §4) | Ventana histórica | Ventana con observabilidad (MTTD medido + 15 + 75 min) | Pérdida evitable (CLP) |
|---|---:|---:|---:|
| Agenda (`272` definitivas × CLP 279.720) | 278 min | 91,4 min (`MTTD 1,4 min`) | 51.069.225 |
| CRM (`65` sin recontacto × CLP 186.480) | 145 min | 91,8 min (`MTTD 1,8 min`) | 4.447.226 |
| Pagos (`47` reservas × CLP 1.132.200) | 160 min | 92,6 min (`MTTD 2,6 min`) | 22.416.145 |
| Costos operativos proporcionales | 278 min | 91,4 min | 9.011.169 |
| **Total evitable (1 incidente similar)** | | | **86.943.765** (≈ USD 91.520) |

- **Punto de equilibrio:** `CLP 296.889 ÷ CLP 556.991/min` = **0,53 minutos (~32 segundos)** de un incidente equivalente.
- **ROI (1 incidente/año, escenario base):** **29.185 %** · **Razón beneficio/costo:** **293 : 1**.
- **Análisis de sensibilidad (±50 % en MTTA y mitigación):** pesimista (MTTA 22,5 · mit. 112,5 min) → **CLP 53.726.904** evitados (**ROI 17.997 %**); base → **CLP 86.943.765** (**ROI 29.185 %**); optimista (MTTA 7,5 · mit. 37,5 min) → **CLP 120.160.627** (**ROI 40.373 %**).

**Cobertura de los controles de costo.** La alarma FinOps vigila la ingesta de logs, que representa el **22,1 %** (USD 69,03 de USD 312,51) del costo anual del escenario C. El resto lo cubren el AWS Budget (100 % del gasto de la cuenta, con pronóstico), la retención de 14 días, el tope de 2 GB de la TSDB y la cardinalidad acotada de las métricas (4 métricas sin dimensiones, frente a 720 del escenario A).

### 4.7 Evidencias dinámicas: los tres dashboards frente al incidente

Grabaciones de la corrida oficial convertidas a GIF (`scripts/convertir_gif.sh`). Cada dashboard usa un lenguaje y una semaforización adaptados a su audiencia.

#### Dashboard 1 — Infraestructura (Audiencia: SRE / Ingeniería)

![Dashboard de Infraestructura animado durante la simulación](evidencias/gifs/dashboard_infraestructura.gif)

*Animación 1 (`dashboard_infraestructura.gif`). Evolución sobre los 62 min reales (`17:21–18:23Z`): la CPU del host se mantiene baja y estable mientras `db_lenta` eleva el p95 de las plataformas sobre el umbral preventivo de 0,8 s y `gateway_lento` dispara la latencia del proveedor externo por encima de 9 s antes de recuperarse.*

![Captura estática Dashboard de Infraestructura](evidencias/capturas/08_grafana_infraestructura_incidente.png)

#### Dashboard 2 — Negocio (Audiencia: Gerencia Comercial)

![Dashboard de Negocio animado durante la simulación](evidencias/gifs/dashboard_negocio.gif)

*Animación 2 (`dashboard_negocio.gif`). Expone las dos fallas invisibles para la infraestructura: en `agenda_silenciosa` los agendamientos confirmados caen a 0 mientras las solicitudes y el sitio siguen en verde; luego `crm_huerfano` separa oportunidades creadas vs. vinculadas y `gateway_rechazos` lleva los rechazos a rojo, recuperándose todo tras el rollback.*

![Captura estática Dashboard de Negocio](evidencias/capturas/09_grafana_negocio_incidente.png)

#### Dashboard 3 — Costos y Pérdidas (Audiencia: Gerencia General y Finanzas)

![Dashboard de Costos y Pérdidas animado durante la simulación](evidencias/gifs/dashboard_costos_perdidas.gif)

*Animación 3 (`dashboard_costos_perdidas.gif`). Traduce las fallas en tiempo real a CLP/min y pérdida acumulada por vector (rotulado expresamente con volumen simulado) junto al costo medido de ingesta en CloudWatch (`USD 0,0149` en la corrida) y el punto de equilibrio de la plataforma.*

![Captura estática Dashboard de Costos y Pérdidas](evidencias/capturas/10_grafana_costos_perdidas_incidente.png)

---

## 5. Conclusiones y recomendación ejecutiva

**Pilares de la solución:**

1. **Del síntoma técnico al resultado de negocio.** La falla más costosa del incidente (Agenda respondiendo `201` sin guardar) no altera ninguna métrica técnica. La solución la detecta porque mide lo que el negocio necesita: agendamientos confirmados frente a solicitados, oportunidades con cliente y pagos aprobados. En la corrida oficial, la alarma de agenda se activó **1,4 minutos reales (9 min equiv. ×6)** después de la falla, frente a las 3 h 08 min del post-mortem.
2. **Cada falla tiene un detector y un dueño.** Las cinco fallas del incidente quedaron cubiertas: cuatro con alarmas de CloudWatch sobre métricas personalizadas (1,4 a 2,6 min reales) y `db_lenta` con el p95 de Grafana sobre el umbral temprano de 800 ms. Cada alarma lleva la etiqueta de su equipo responsable, avisa la falla **y la recuperación**, y se calibró con la línea base medida para no generar ruido.
3. **Trazabilidad verificable.** Cada aviso se puede seguir hasta el evento JSON que lo originó (`request_id`, sucursal) y cruzar con la bitácora del simulador y el historial de la alarma. La propia cadena está vigilada: si dejan de llegar logs, la alarma `Logs-Sin-Ingesta` lo avisa.
4. **Un costo marginal frente al riesgo.** El escenario productivo cuesta **USD 312,51 (CLP 296.889) al año**, equivalente a **0,53 minutos (~32 segundos)** del incidente, con todos los servicios costeados (incluido el archivo en S3) y controles que cubren el 100 % del gasto (Budget + alarma de ingesta + retención acotada).

**Continuidad, escalabilidad y riesgos.** El piloto concentra todo en una instancia: si la EC2 cae, se pierden temporalmente Grafana y Prometheus, aunque las alarmas de CloudWatch siguen evaluando y `Logs-Sin-Ingesta` avisa la caída. En producción, el monitoreo se separa en su propio nodo (o en Amazon Managed Service for Prometheus y Managed Grafana), los logs se archivan en S3 Glacier pasado el período en caliente y las métricas se agregan por servicio y no por instancia, para que el costo no crezca con el número de servidores. Las limitaciones de esta validación quedan declaradas: el volumen de la simulación no es el del incidente real (demuestra la detección, no la magnitud de la pérdida) y el Learner Lab no permite activar etiquetas de asignación de costos.

**Recomendación ejecutiva.** Se recomienda **aprobar** el paso a producción del escenario C con un presupuesto anual de **USD 312,51 (CLP 296.889)**, condicionado a: (1) asignar el correo o canal de guardia de cada equipo responsable a los tópicos SNS; (2) activar las *Cost Allocation Tags* desde la cuenta de administración para habilitar el *showback* por centro de costos; y (3) ejecutar las medidas de proceso del post-mortem: no desplegar en días de campaña (AC-8), mover los reportes analíticos a una réplica de lectura (AC-9) y probar la persistencia y no solo el código HTTP antes de cada despliegue (AC-10).

En conclusión, el incidente no se repitió porque las fallas desaparecieran: se repitió en la simulación y esta vez fue visible en minutos, con un responsable notificado y la pérdida medida en pesos. La observabilidad deja de ser un gasto de TI y pasa a proteger el ingreso comercial de Andys Motors, por menos de lo que cuesta un minuto de ceguera.

---

## 6. Referencias

Amazon Web Services. (s. f.-a). *Amazon CloudWatch Logs user guide*. https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/WhatIsCloudWatchLogs.html

Amazon Web Services. (s. f.-b). *Amazon CloudWatch pricing*. https://aws.amazon.com/cloudwatch/pricing/

Amazon Web Services. (s. f.-c). *Using Amazon CloudWatch alarms*. https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/AlarmThatSendsEmail.html

Amazon Web Services. (s. f.-d). *Best practices for tagging AWS resources*. https://docs.aws.amazon.com/whitepapers/latest/tagging-best-practices/tagging-best-practices.html

Beyer, B., Jones, C., Petoff, J., & Murphy, N. R. (Eds.). (2016). *Site reliability engineering: How Google runs production systems*. O'Reilly Media. https://sre.google/sre-book/table-of-contents/

FinOps Foundation. (s. f.). *FinOps framework*. https://www.finops.org/framework/

Grafana Labs. (s. f.). *Grafana documentation*. https://grafana.com/docs/grafana/latest/

Prometheus Authors. (s. f.). *Querying basics*. https://prometheus.io/docs/prometheus/latest/querying/basics/

---

## 7. Mapa del repositorio y reproducción

```text
├── README.md                     Este informe
├── terraform/                    EC2, SG, Log Group, filtros, alarmas, SNS, Budget y dashboard (comentado línea por línea)
├── monitoring/                   Docker Compose del stack, prometheus.yml, aprovisionamiento y dashboards de Grafana
├── cloudwatch/                   Configuración del CloudWatch Agent, consultas Logs Insights y dashboard exportado
├── queries/promql_consultas.md   Consultas PromQL explicadas
├── scripts/                      Generador de dashboards, auditorías, MTTD, inventario, GIF y control de evidencias
├── costos/                       Modelo FinOps, CSV de 12 meses, inventario medido y salidas reales de la CLI
├── diagramas/                    Diagramas draw.io (.xml editable + .png)
└── evidencias/                   Capturas, GIF y bitácora de la simulación
```

**Reproducir** (Learner Lab activo):

```bash
cd terraform && cp terraform.tfvars.example terraform.tfvars   # escribir la IP propia /32
terraform init && terraform plan -out=tfplan && terraform apply tfplan
rsync -az -e "ssh -i labsuser.pem" ../monitoring/ ec2-user@<IP>:~/eft-monitoring/
ssh -i labsuser.pem ec2-user@<IP> 'cd ~/eft-monitoring && docker compose -f docker-compose.monitoring.yml up -d'
# Confirmar las suscripciones SNS del correo y luego, en la instancia:
cd ~/ADY1103-Activities/Casos/AndysMotors/eft && set -a && . ../demo/.env && set +a
python3 scripts/simular_incidente.py --salida ~/evidencias_eft/
```

**Limpieza:** detener la simulación, `docker compose down` en ambos stacks y ejecutar manualmente `terraform destroy` desde `terraform/`. El Learner Lab cuenta también las instancias detenidas.
