# Consultas PromQL — aislamiento de fallas (Andys Motors · INC-2026-1114)

Todas las consultas se ejecutan sobre el Prometheus del repositorio (`monitoring/prometheus.yml`, scrape de 15 s). Las ventanas de `rate()` usan 2 minutos: con 15 s de scrape entregan al menos 8 muestras, lo que basta para estabilizar la curva sin ocultar un cambio que dura pocos minutos (con el reloj ×6, cada minuto real equivale a 6 minutos del incidente).

**Principios de optimización aplicados:**
- **Agregar antes de calcular percentiles.** `histogram_quantile` recibe los *buckets* ya sumados `by (le, …)`. Promediar percentiles ya calculados no es válido matemáticamente.
- **Cardinalidad acotada.** Se agrupa solo por `servicio`, `le` o `resultado`; nunca por `route` o `request_id`.
- **Divisiones seguras.** `clamp_min(…, 1e-6)` evita la división por cero cuando una plataforma no recibe tráfico.
- **Contar lo bueno en vez de restar lo malo** (consulta 6): si no hay errores, la serie no desaparece.

---

## 1. Saturación de CPU del host EC2

```promql
100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[2m])) * 100)
```
- **Qué mide:** porcentaje de CPU ocupada (100 − tiempo ocioso), promediado entre los núcleos de la t3.medium.
- **Qué aísla:** descarta la hipótesis «la carga tumbó el sistema». En el incidente original la CPU no pasó del 46 %; en la simulación se mantiene plana mientras fallan agenda, CRM y pagos. **Una métrica de infraestructura sana no implica un negocio sano.**
- **Umbral (dashboard 1):** verde < 70 %, amarillo 70–85 %, rojo ≥ 85 %.

## 2. Presión de memoria del host

```promql
(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100
```
- **Qué mide:** memoria realmente usada. `MemAvailable` descuenta la caché que el kernel puede liberar, a diferencia de `MemFree`.
- **Qué aísla:** confirma que los 11 contenedores caben en 4 GiB (por eso t3.medium y no t3.small) y descarta fallas por OOM.

## 3. Latencia p95 por plataforma

```promql
histogram_quantile(0.95, sum by (le, servicio) (rate(http_request_duration_seconds_bucket[2m])))
```
- **Qué mide:** tiempo bajo el cual responde el 95 % de las peticiones de cada plataforma.
- **Qué aísla:** `db_lenta` suma entre 300 y 900 ms por consulta a la base de datos y eleva **a la vez** el p95 de stock, agenda, CRM y pagos (todas usan PostgreSQL), mientras `web` sube menos. El patrón «varias plataformas a la vez y una dependencia común» apunta a la base de datos.
- **Umbrales:** 0,8 s alerta temprana (SLO de la EP1), 2 s SLO y 3 s SLA del post-mortem.

## 4. Latencia p95 del proveedor externo de pagos

```promql
histogram_quantile(0.95, sum by (le) (rate(dependencia_request_duration_seconds_bucket{destino="gateway-externo"}[2m])))
```
- **Qué mide:** cuánto tarda **el tercero** en responder, medido desde la plataforma de pagos (métrica de dependencia, no de la petición entrante).
- **Qué aísla:** `gateway_lento` (3–8 s por autorización). Separa «nos falla un proveedor» de «nos falla nuestra base de datos». Ese diagnóstico faltó en el post-mortem, donde el ticket se trató como un P3 atribuido al proveedor sin datos.

## 5. Tasa de errores 5xx y rechazos 402 por plataforma

```promql
100 * sum by (servicio) (rate(http_requests_total{status_code=~"5..|402"}[2m]))
    / clamp_min(sum by (servicio) (rate(http_requests_total[2m])), 1e-6)
```
- **Qué mide:** porcentaje de respuestas fallidas por plataforma. Se incluye el 402 porque, para el negocio, un pago rechazado es una venta que no se cierra.
- **Qué aísla:** `gateway_rechazos` (≈ 45 % de rechazo frente al 4 % normal) aparece solo en `pagos`.
- **Umbrales:** verde < 1 %, amarillo 1–5 %, rojo ≥ 5 %.

## 6. SLI de disponibilidad técnica por plataforma

```promql
100 * sum by (servicio) (rate(http_requests_total{status_code!~"5.."}[5m]))
    / sum by (servicio) (rate(http_requests_total[5m]))
```
- **Qué mide:** respuestas no-5xx ÷ respuestas totales: el SLI de disponibilidad del post-mortem (SLO 99,5 %, SLA 99,0 %).
- **Por qué así:** contar las respuestas buenas mantiene la serie aunque no haya errores (la versión con `or vector(0)` no emparejaba etiquetas).

---

## Consultas de negocio y de valorización (dashboards 2 y 3)

| Objetivo | PromQL |
|---|---|
| Éxito de agenda (%) | `100 * sum(rate(agendamientos_confirmados_total[5m])) / clamp_min(sum(rate(agendamientos_solicitados_total[5m])), 1e-9)` |
| Reservas no guardadas por sucursal | `clamp_min(sum by (sucursal) (increase(agendamientos_solicitados_total[$__range])) - sum by (sucursal) (increase(agendamientos_confirmados_total[$__range])), 0)` |
| Pérdida por agenda (CLP) | `clamp_min(sum(increase(agendamientos_solicitados_total[$__range])) - sum(increase(agendamientos_confirmados_total[$__range])), 0) * 279720` |
| Pérdida por CRM (CLP) | `clamp_min(sum(increase(oportunidades_creadas_total[$__range])) - sum(increase(oportunidades_vinculadas_total[$__range])), 0) * 186480` |
| Pérdida por pagos (CLP) | `clamp_min(sum(increase(pagos_total{resultado!="aprobado"}[$__range])) - 0.04 * sum(increase(pagos_total[$__range])), 0) * 0.22 * 1132200` |
| Ritmo de pérdida (CLP/min) | misma lógica con `rate(…[2m]) * 60` en lugar de `increase(…[$__range])` |

Los valores 279.720, 186.480 y 1.132.200 son el valor esperado de cada evento perdido (margen × conversión) según la sección 4.2 del post-mortem; 0,04 es la tasa normal de rechazo y 0,22 la proporción de clientes que abandonó la compra.

Evidencia de ejecución: `evidencias/capturas/04_*`–`07_*` (consultas en Prometheus durante la simulación) y los GIF de `evidencias/gifs/`.
