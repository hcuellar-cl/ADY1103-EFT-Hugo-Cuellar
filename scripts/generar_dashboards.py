#!/usr/bin/env python3
"""Genera los 3 dashboards de Grafana (Infraestructura, Negocio, Costos y Pérdidas) como JSON versionado.

Dashboards como código: cada panel declara título, descripción, unidad, ejes y umbrales de color
(semaforización según SLO/SLA del post-mortem). Uso:

    python3 scripts/generar_dashboards.py          # escribe monitoring/dashboards/*.json
"""
import json
from pathlib import Path

DESTINO = Path(__file__).resolve().parent.parent / "monitoring" / "dashboards"
PROM = {"type": "prometheus", "uid": "prometheus"}
CW = {"type": "cloudwatch", "uid": "cloudwatch"}

# Parámetros económicos del POST-MORTEM §4.2 (CLP por evento perdido) y supuestos del modelo
CLP_AGENDA, CLP_CRM, CLP_RESERVA = 279720, 186480, 1132200
TASA_RECHAZO_NORMAL, ABANDONO = 0.04, 0.22
USD_CLP = 950
# Resultados de costos/proyeccion_finops.py (precios de lista us-east-1, ingesta medida)
COSTO_B_USD_MES = 37.3   # Piloto EFT: t3.medium all-in-one
COSTO_OBS_USD_MES = 23.0  # Producción recomendada (escenario C): nodo de monitoreo dedicado + archivo S3
PERDIDA_CLP_MIN = 556991  # 154.843.440 CLP / 278 min del incidente


def clp(n):
    """Formato chileno de miles: 279720 -> 279.720."""
    return f"{n:,}".replace(",", ".")


def umbrales(*pasos):
    """pasos = (color, valor), el primero con valor None (base)."""
    return {"mode": "absolute", "steps": [{"color": c, "value": v} for c, v in pasos]}


def panel(tipo, titulo, desc, x, y, w, h, targets, unidad="short", umbr=None, ds=PROM, extra=None, custom=None, opciones=None):
    if tipo == "bargauge":
        extra = {"min": 0, **(extra or {})}  # Barras desde 0: si no, la barra del menor valor se ve vacía
    p = {
        "type": tipo, "title": titulo, "description": desc, "datasource": ds,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "targets": targets,
        "fieldConfig": {"defaults": {"unit": unidad, "color": {"mode": "thresholds" if umbr else "palette-classic"},
                                     "thresholds": umbr or umbrales(("green", None)), "custom": custom or {}},
                        "overrides": []},
        "options": opciones or {},
    }
    if extra:
        p["fieldConfig"]["defaults"].update(extra)
    return p


def q(expr, leyenda="", ref="A", instant=False):
    t = {"refId": ref, "expr": expr, "legendFormat": leyenda, "datasource": PROM, "range": not instant, "instant": instant}
    return t


def reduce_opts(calc="lastNotNull"):
    return {"reduceOptions": {"calcs": [calc], "fields": "", "values": False}}


def ts_custom(eje, linea_umbral=False):
    c = {"axisLabel": eje, "lineWidth": 2, "fillOpacity": 12, "showPoints": "never", "spanNulls": True}
    if linea_umbral:
        c["thresholdsStyle"] = {"mode": "line+area"}
    return c


TS_OPTS = {"legend": {"displayMode": "table", "placement": "right", "calcs": ["lastNotNull", "max"]},
           "tooltip": {"mode": "multi", "sort": "desc"}}
STAT_OPTS = {**reduce_opts(), "colorMode": "background", "graphMode": "area", "textMode": "value_and_name", "justifyMode": "center"}


def texto(md, y=0, h=3):
    return {"type": "text", "title": "", "gridPos": {"x": 0, "y": y, "w": 24, "h": h},
            "options": {"mode": "markdown", "content": md}}


def dashboard(uid, titulo, desc, tags, paneles, refresco="10s"):
    for i, p in enumerate(paneles, 1):
        p["id"] = i
    return {"uid": uid, "title": titulo, "description": desc, "tags": tags, "timezone": "browser",
            "refresh": refresco, "time": {"from": "now-75m", "to": "now"}, "schemaVersion": 39,
            "editable": False, "graphTooltip": 1, "panels": paneles}


# =============================================================================
# 1. INFRAESTRUCTURA — audiencia SRE / ingeniería (lenguaje técnico)
# =============================================================================
p95_http = 'histogram_quantile(0.95, sum by (le, servicio) (rate(http_request_duration_seconds_bucket[2m])))'
p95_gw = 'histogram_quantile(0.95, sum by (le) (rate(dependencia_request_duration_seconds_bucket{destino="gateway-externo"}[2m])))'
err = ('100 * sum by (servicio) (rate(http_requests_total{status_code=~"5..|402"}[2m])) '
       '/ clamp_min(sum by (servicio) (rate(http_requests_total[2m])), 1e-6)')
infra = dashboard(
    "andys-infra", "Andys Motors · 1. Infraestructura (SRE)",
    "Salud técnica de la plataforma: host EC2 (USE) y métricas RED por plataforma. Umbrales: SLO p95 2 s, SLA 3 s, alerta temprana 0,8 s (EP1).",
    ["Audiencia:SRE", "CentroDeCostos:CC-1020-TI", "Responsable:sre-andysmotors", "Plataforma:transversal", "Proyecto:AndysMotors-Observabilidad"],
    [
        texto("### Infraestructura · Andys Motors (INC-2026-1114)\n**Pregunta:** ¿la plataforma está sana y qué componente o dependencia se degradó? "
              "Verde < SLO · amarillo entre la alerta temprana y el SLO · rojo ≥ SLA. *La CPU sana no implica negocio sano: ver dashboard de Negocio.*"),
        panel("stat", "Targets de Prometheus (1 = UP)", "Resultado del último scrape por job. 0 = target caído o inaccesible.", 0, 3, 24, 4,
              [q("up", "{{job}}")], "none", umbrales(("red", None), ("green", 1)),
              extra={"mappings": [{"type": "value", "options": {"0": {"text": "DOWN", "color": "red"}, "1": {"text": "UP", "color": "green"}}}]},
              opciones={**reduce_opts(), "colorMode": "background", "graphMode": "none", "textMode": "value_and_name", "orientation": "vertical"}),
        panel("gauge", "CPU del host EC2 (%)", "100 − % idle promedio de los núcleos (node_exporter). Verde < 70 %, amarillo 70–85 %, rojo ≥ 85 %.", 0, 7, 6, 7,
              [q('100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[2m])) * 100)', "CPU")], "percent",
              umbrales(("green", None), ("yellow", 70), ("red", 85)), extra={"min": 0, "max": 100},
              opciones={**reduce_opts(), "showThresholdMarkers": True}),
        panel("gauge", "Memoria usada del host (%)", "(1 − MemAvailable / MemTotal) × 100. Justifica el tamaño t3.medium (4 GiB).", 6, 7, 6, 7,
              [q("(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100", "RAM")], "percent",
              umbrales(("green", None), ("yellow", 70), ("red", 85)), extra={"min": 0, "max": 100},
              opciones={**reduce_opts(), "showThresholdMarkers": True}),
        panel("gauge", "Disco raíz usado (%)", "Uso del volumen gp3 de 20 GiB (imágenes Docker + TSDB).", 12, 7, 6, 7,
              [q('100 * (1 - node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs|overlay"} / node_filesystem_size_bytes{mountpoint="/",fstype!~"tmpfs|overlay"})', "Disco")],
              "percent", umbrales(("green", None), ("yellow", 70), ("red", 85)), extra={"min": 0, "max": 100},
              opciones={**reduce_opts(), "showThresholdMarkers": True}),
        panel("bargauge", "Event loop lag p99 por plataforma (s)", "Retraso del event loop de Node.js: si sube, el proceso está saturado aunque la CPU del host no lo muestre.", 18, 7, 6, 7,
              [q("max by (servicio) (nodejs_eventloop_lag_p99_seconds)", "{{servicio}}")], "s",
              umbrales(("green", None), ("yellow", 0.1), ("red", 0.5)),
              opciones={**reduce_opts(), "orientation": "horizontal", "displayMode": "gradient", "showUnfilled": True, "minVizHeight": 16}),
        panel("timeseries", "Latencia p95 por plataforma (s)", "histogram_quantile sobre los buckets sumados por servicio. db_lenta sube stock, agenda, CRM y pagos a la vez.", 0, 14, 12, 8,
              [q(p95_http, "{{servicio}}")], "s", umbrales(("green", None), ("yellow", 0.8), ("orange", 2), ("red", 3)),
              custom=ts_custom("segundos (p95)", True), opciones=TS_OPTS),
        panel("timeseries", "Latencia p95 del proveedor externo de pagos (s)", "dependencia_request_duration_seconds{destino=\"gateway-externo\"}: aísla gateway_lento (la CPU no cambia).", 12, 14, 12, 8,
              [q(p95_gw, "gateway-externo p95")], "s", umbrales(("green", None), ("yellow", 0.8), ("orange", 2), ("red", 3)),
              custom=ts_custom("segundos (p95)", True), opciones=TS_OPTS),
        panel("timeseries", "Tráfico por plataforma (peticiones/s)", "rate de http_requests_total por servicio. La campaña (min 15) eleva el tráfico ~2,5 veces.", 0, 22, 12, 8,
              [q("sum by (servicio) (rate(http_requests_total[1m]))", "{{servicio}}")], "reqps", custom=ts_custom("peticiones por segundo"), opciones=TS_OPTS),
        panel("timeseries", "Errores 5xx + rechazos 402 (% de peticiones)", "Línea base medida en pagos y gateway: ≈ 4 % de rechazos normales del proveedor + ≈ 1 % de errores (≈ 5–6 %). gateway_rechazos la lleva a ≈ 45 %. Verde < 6 %, amarillo 6–10 %, rojo ≥ 10 % (SLA de rechazo de pagos).", 12, 22, 12, 8,
              [q(err, "{{servicio}}")], "percent", umbrales(("green", None), ("yellow", 6), ("red", 10)),
              custom=ts_custom("% de peticiones", True), opciones=TS_OPTS),
        panel("timeseries", "Red del host EC2 (bytes/s)", "Recepción y transmisión de la interfaz principal (sin loopback ni bridges de Docker).", 0, 30, 24, 7,
              [q('sum(rate(node_network_receive_bytes_total{device!~"lo|veth.*|docker.*|br-.*"}[2m]))', "recibido", "A"),
               q('sum(rate(node_network_transmit_bytes_total{device!~"lo|veth.*|docker.*|br-.*"}[2m]))', "transmitido", "B")],
              "Bps", custom=ts_custom("bytes por segundo"), opciones=TS_OPTS),
    ])

# =============================================================================
# 2. NEGOCIO — audiencia Gerencia Comercial (lenguaje ejecutivo)
# =============================================================================
exito_agenda = ('100 * sum(rate(agendamientos_confirmados_total[5m])) '
                '/ clamp_min(sum(rate(agendamientos_solicitados_total[5m])), 1e-9)')
negocio = dashboard(
    "andys-negocio", "Andys Motors · 2. Negocio (Gerencia Comercial)",
    "¿Se están concretando los agendamientos, las oportunidades y los pagos? Semáforo según SLO 99 % / SLA 98 % de éxito de agenda.",
    ["Audiencia:Gerencia-Comercial", "CentroDeCostos:CC-2040-COMERCIAL", "Responsable:equipo-comercial", "Plataforma:agenda", "Proyecto:AndysMotors-Core"],
    [
        texto("### Negocio · Andys Motors\n**Pregunta:** ¿los clientes están logrando agendar, los vendedores ven a sus clientes y los pagos se aprueban? "
              "Estas señales **no aparecen** en el dashboard técnico: el 14 de noviembre todo estaba verde mientras el éxito de agenda era 0 %."),
        panel("stat", "Agendamientos realmente guardados (%)", "Confirmados en base de datos ÷ solicitados (últimos 5 min). Verde ≥ 99 % (SLO), amarillo 98–99 %, rojo < 98 % (SLA).", 0, 3, 6, 7,
              [q(exito_agenda, "Éxito de agenda")], "percent", umbrales(("red", None), ("yellow", 98), ("green", 99)),
              extra={"decimals": 1, "max": 100}, opciones=STAT_OPTS),
        panel("timeseries", "Agendamientos: pedidos vs. guardados vs. lo que el sitio cree (por minuto)", "Si 'guardados' se aplana mientras 'pedidos' sube, se están perdiendo clientes (agenda_silenciosa). El sitio web cuenta como éxito cualquier 201.", 6, 3, 18, 7,
              [q("sum(rate(agendamientos_solicitados_total[1m])) * 60", "Pedidos por clientes", "A"),
               q("sum(rate(agendamientos_confirmados_total[1m])) * 60", "Guardados en base de datos", "B"),
               q('sum(rate(visitas_agendadas_sitio_total{resultado="ok"}[1m])) * 60', "El sitio cree que se agendaron", "C")],
              "short", custom=ts_custom("agendamientos por minuto"), opciones=TS_OPTS),
        panel("bargauge", "Clientes con reserva NO guardada, por sucursal", "Agendamientos pedidos − guardados en el rango visible. Cada uno es un cliente que llegará a una reserva inexistente.", 0, 10, 12, 8,
              [q("clamp_min(sum by (sucursal) (increase(agendamientos_solicitados_total[$__range])) - sum by (sucursal) (increase(agendamientos_confirmados_total[$__range])), 0)", "{{sucursal}}", instant=True)],
              "short", umbrales(("green", None), ("yellow", 1), ("red", 5)), extra={"decimals": 0},
              opciones={**reduce_opts(), "orientation": "horizontal", "displayMode": "gradient", "showUnfilled": True, "minVizHeight": 16}),
        panel("timeseries", "Oportunidades: creadas vs. con cliente asignado (por minuto)", "Si se separan, los vendedores no ven a sus clientes (crm_huerfano).", 12, 10, 12, 8,
              [q("sum(rate(oportunidades_creadas_total[1m])) * 60", "Creadas", "A"),
               q("sum(rate(oportunidades_vinculadas_total[1m])) * 60", "Con cliente asignado", "B")],
              "short", custom=ts_custom("oportunidades por minuto"), opciones=TS_OPTS),
        panel("timeseries", "Pagos por resultado (por minuto)", "Aprobados, rechazados por el proveedor y con error.", 0, 18, 12, 8,
              [q("sum by (resultado) (rate(pagos_total[1m])) * 60", "{{resultado}}")], "short",
              custom={**ts_custom("pagos por minuto"), "stacking": {"mode": "normal"}, "drawStyle": "bars", "fillOpacity": 70}, opciones=TS_OPTS),
        panel("gauge", "Pagos rechazados (%)", "Rechazados ÷ total (últimos 5 min). Normal ≈ 4 %. Verde ≤ 4 %, amarillo 4–10 %, rojo > 10 %.", 12, 18, 6, 8,
              [q('100 * sum(rate(pagos_total{resultado="rechazado"}[5m])) / clamp_min(sum(rate(pagos_total[5m])), 1e-9)', "Rechazo")],
              "percent", umbrales(("green", None), ("yellow", 4), ("red", 10)), extra={"min": 0, "max": 60, "decimals": 1},
              opciones={**reduce_opts(), "showThresholdMarkers": True}),
        panel("stat", "Oportunidades sin cliente (%)", "Creadas sin vincular ÷ creadas (últimos 5 min). Debe ser 0 %.", 18, 18, 6, 4,
              [q("100 * clamp_min(sum(rate(oportunidades_creadas_total[5m])) - sum(rate(oportunidades_vinculadas_total[5m])), 0) / clamp_min(sum(rate(oportunidades_creadas_total[5m])), 1e-9)", "Huérfanas")],
              "percent", umbrales(("green", None), ("yellow", 1), ("red", 5)), extra={"decimals": 1}, opciones=STAT_OPTS),
        panel("stat", "Monto aprobado en el rango (CLP)", "Suma de pagos aprobados (monto_transado_clp_total) en el rango visible.", 18, 22, 6, 4,
              [q("sum(increase(monto_transado_clp_total[$__range]))", "CLP", instant=True)], "locale", umbrales(("blue", None)),
              extra={"decimals": 0}, opciones={**STAT_OPTS, "graphMode": "none"}),
    ])

# =============================================================================
# 3. COSTOS Y PÉRDIDAS — audiencia Gerencia General y Finanzas
# =============================================================================
perd_agenda = f"clamp_min(sum(increase(agendamientos_solicitados_total[$__range])) - sum(increase(agendamientos_confirmados_total[$__range])), 0) * {CLP_AGENDA}"
perd_crm = f"clamp_min(sum(increase(oportunidades_creadas_total[$__range])) - sum(increase(oportunidades_vinculadas_total[$__range])), 0) * {CLP_CRM}"
perd_pagos = (f'clamp_min(sum(increase(pagos_total{{resultado!="aprobado"}}[$__range])) - {TASA_RECHAZO_NORMAL} * sum(increase(pagos_total[$__range])), 0) '
              f"* {ABANDONO} * {CLP_RESERVA}")
ritmo_agenda = f"clamp_min(sum(rate(agendamientos_solicitados_total[2m])) - sum(rate(agendamientos_confirmados_total[2m])), 0) * 60 * {CLP_AGENDA}"
ritmo_crm = f"clamp_min(sum(rate(oportunidades_creadas_total[2m])) - sum(rate(oportunidades_vinculadas_total[2m])), 0) * 60 * {CLP_CRM}"
ritmo_pagos = (f'clamp_min(sum(rate(pagos_total{{resultado!="aprobado"}}[2m])) - {TASA_RECHAZO_NORMAL} * sum(rate(pagos_total[2m])), 0) '
               f"* 60 * {ABANDONO} * {CLP_RESERVA}")
total = f"({perd_agenda}) + ({perd_crm}) + ({perd_pagos})"
equilibrio_min = COSTO_OBS_USD_MES * 12 * USD_CLP / PERDIDA_CLP_MIN
nota_sim = "Valorizado con el volumen de la SIMULACIÓN (generador de ~6–15 req/s, reloj ×6) y los parámetros del POST-MORTEM §4.2."
costos = dashboard(
    "andys-costos", "Andys Motors · 3. Costos y Pérdidas (Gerencia General y Finanzas)",
    "¿Cuánto dinero estamos perdiendo ahora y cuánto cuesta evitarlo? " + nota_sim,
    ["Audiencia:Gerencia-General", "CentroDeCostos:CC-3010-FINANZAS", "Responsable:finops-andysmotors", "Plataforma:transversal", "Proyecto:AndysMotors-Observabilidad"],
    [
        texto("### Costos y Pérdidas · Andys Motors\n**Pregunta:** ¿cuánto dinero perdemos por minuto y cuánto cuesta observar? "
              f"Valor por evento perdido: agenda **CLP {clp(CLP_AGENDA)}**, oportunidad **CLP {clp(CLP_CRM)}**, reserva **CLP {clp(CLP_RESERVA)}** × 22 % de abandono sobre el 4 % normal. "
              "*Las pérdidas mostradas usan el volumen simulado; las cifras del incidente real (CLP 154.843.440) están en el post-mortem.*"),
        panel("stat", "Pérdida estimada en el rango (CLP)", "Agenda + CRM + pagos en exceso. " + nota_sim, 0, 3, 8, 6,
              [q(total, "Pérdida bruta", instant=True)], "locale", umbrales(("green", None), ("yellow", 1), ("red", 1000000)),
              extra={"decimals": 0}, opciones={**STAT_OPTS, "graphMode": "none"}),
        panel("stat", "Pérdida estimada en el rango (USD)", f"Misma pérdida convertida a 1 USD = CLP {USD_CLP}.", 8, 3, 8, 6,
              [q(f"({total}) / {USD_CLP}", "USD", instant=True)], "currencyUSD", umbrales(("green", None), ("yellow", 1), ("red", 1000)),
              extra={"decimals": 0}, opciones={**STAT_OPTS, "graphMode": "none"}),
        panel("stat", "Un año de observabilidad equivale a… (minutos de incidente)", f"Costo anual del escenario C (USD {COSTO_OBS_USD_MES}/mes × 12 × {USD_CLP}) ÷ pérdida promedio del incidente (CLP {clp(PERDIDA_CLP_MIN)}/min). Modelo: costos/proyeccion_finops.py.", 16, 3, 8, 6,
              [q(f"vector({equilibrio_min:.4f})", "minutos", instant=True)], "m", umbrales(("green", None)),
              extra={"decimals": 2}, opciones={**STAT_OPTS, "graphMode": "none"}),
        panel("timeseries", "Ritmo de pérdida por vector (CLP por minuto)", "Responde «¿cuánto perdemos por minuto ahora?». Ventana móvil de 2 min. " + nota_sim, 0, 9, 16, 9,
              [q(ritmo_agenda, "Agenda (reservas no guardadas)", "A"), q(ritmo_crm, "CRM (oportunidades sin cliente)", "B"),
               q(ritmo_pagos, "Pagos (rechazos y errores sobre el 4 %)", "C")],
              "locale", custom={**ts_custom("CLP por minuto"), "stacking": {"mode": "normal"}, "fillOpacity": 35}, opciones=TS_OPTS),
        panel("piechart", "Desglose de la pérdida por vector (rango)", "Qué falla explica la mayor parte de la pérdida en el rango visible.", 16, 9, 8, 9,
              [q(perd_agenda, "Agenda", "A", True), q(perd_crm, "CRM", "B", True), q(perd_pagos, "Pagos", "C", True)], "locale",
              extra={"decimals": 0},
              opciones={**reduce_opts(), "pieType": "donut", "legend": {"displayMode": "table", "placement": "right", "values": ["value", "percent"]}}),
        panel("bargauge", "Pérdida neta esperada tras recontacto (CLP, rango)", "Supuestos del post-mortem: 44 % de agendas recuperadas por recontacto (× 0,56) y 60 % de oportunidades recontactadas (× 0,40); pagos ya incluye el 22 % de abandono.", 0, 18, 12, 7,
              [q(f"({perd_agenda}) * 0.56", "Agenda neta", "A", True), q(f"({perd_crm}) * 0.40", "CRM neta", "B", True), q(perd_pagos, "Pagos", "C", True)],
              "locale", umbrales(("green", None), ("orange", 500000), ("red", 2000000)), extra={"decimals": 0},
              opciones={**reduce_opts(), "orientation": "horizontal", "displayMode": "gradient", "showUnfilled": True, "minVizHeight": 16}),
        panel("stat", "Costo de ingesta de logs medido en el rango (USD)", "AWS/Logs IncomingBytes del Log Group (medido por CloudWatch) × USD 0,50 por GB.", 12, 18, 6, 7,
              [{"refId": "A", "datasource": CW, "namespace": "AWS/Logs", "metricName": "IncomingBytes", "region": "us-east-1",
                "dimensions": {"LogGroupName": ["/andysmotors/eft/plataformas"]}, "statistic": "Sum", "period": "300",
                "metricQueryType": 0, "metricEditorMode": 0, "queryMode": "Metrics", "matchExact": True, "hide": True},
               {"refId": "B", "datasource": {"type": "__expr__", "uid": "__expr__"}, "type": "reduce", "expression": "A", "reducer": "sum", "hide": True},
               {"refId": "C", "datasource": {"type": "__expr__", "uid": "__expr__"}, "type": "math", "expression": "$B / 1000000000 * 0.5"}],
              "currencyUSD", umbrales(("green", None), ("yellow", 1)), ds={"type": "datasource", "uid": "-- Mixed --"},
              extra={"decimals": 4, "displayName": "Ingesta medida"}, opciones={**STAT_OPTS, "graphMode": "none", "textMode": "value"}),
        panel("stat", "Costo proyectado de la observabilidad (USD/mes)", "Modelo costos/proyeccion_finops.py con precios de lista us-east-1 e ingesta medida: piloto EFT (B) y producción recomendada (C, con archivo en S3 costeado).", 18, 18, 6, 7,
              [q(f"vector({COSTO_B_USD_MES})", "Piloto (B)", "A", True), q(f"vector({COSTO_OBS_USD_MES})", "Producción (C)", "B", True)],
              "currencyUSD", umbrales(("blue", None)), extra={"decimals": 1},
              opciones={**STAT_OPTS, "graphMode": "none", "orientation": "horizontal"}),
    ], refresco="10s")

if __name__ == "__main__":
    DESTINO.mkdir(parents=True, exist_ok=True)
    for nombre, d in [("01_infraestructura.json", infra), ("02_negocio.json", negocio), ("03_costos_y_perdidas.json", costos)]:
        (DESTINO / nombre).write_text(json.dumps(d, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"{nombre}: {len(d['panels'])} paneles, tipos = {sorted({p['type'] for p in d['panels']})}")
