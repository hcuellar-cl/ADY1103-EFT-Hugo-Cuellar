#!/usr/bin/env python3
"""proyeccion_finops.py — Proyección financiera a 12 meses de la observabilidad de Andys Motors (AC-7).

Escenarios:
  A  Sin control (anti-patrón): logs DEBUG, retención Never Expire, métricas de alta cardinalidad y PutMetricData sin lotes.
  B  Piloto implementado en la EFT: 1 × t3.medium all-in-one, volúmenes MEDIDOS en la simulación.
  C  Producción optimizada: nodo de monitoreo dedicado, retención 14 días + archivo en S3 Glacier IR, métricas agregadas.

Uso:
  python3 costos/proyeccion_finops.py                       # imprime tablas y escribe costos/resumen_costos_12m.csv
  python3 costos/proyeccion_finops.py --mttd 2.2 3.1 2.4    # MTTD medidos (min) de agenda, CRM y pagos
  python3 costos/proyeccion_finops.py --verificar           # además ejecuta las comprobaciones aritméticas

Precios de lista us-east-1 (USD), tomados de las páginas oficiales de precios de AWS porque la Price List API
(pricing:GetProducts) está denegada en el Learner Lab (ver costos/salidas_cli/intentos_billing.txt).
"""
import argparse, csv, json
from pathlib import Path

AQUI = Path(__file__).resolve().parent

# --------------------------------------------------------------------------- precios de lista (us-east-1, USD)
P = {
    "t3_medium_h": 0.0416, "t3_small_h": 0.0208,          # EC2 On-Demand Linux
    "gp3_gb_mes": 0.08,                                  # EBS gp3
    "logs_ingesta_gb": 0.50, "logs_almac_gb_mes": 0.03,  # CloudWatch Logs (Standard)
    "insights_gb": 0.005, "live_tail_min": 0.01,         # Logs Insights por GB escaneado · Live Tail por minuto
    "metrica_mes": 0.30, "alarma_mes": 0.10,             # Métrica personalizada (primeras 10.000) · alarma estándar
    "dashboard_mes": 3.00, "dashboards_gratis": 3,       # Dashboards de CloudWatch
    "getmetricdata_1000": 0.01, "putmetricdata_1000": 0.01,  # API de métricas por cada 1.000 métricas/solicitudes
    "s3_gir_gb_mes": 0.004, "s3_put_1000": 0.005, "s3_transicion_1000": 0.02,  # S3 Glacier Instant Retrieval
}
HORAS_MES = 730
USD_CLP = 950

# --------------------------------------------------------------------------- volúmenes
inv_path = AQUI / "inventario_medido.json"
if inv_path.exists():  # Volumen medido durante la corrida oficial (scripts/medir_inventario_cw.sh)
    inv = json.loads(inv_path.read_text())
    BYTES_HORA_PICO = inv["log_group_eft"]["bytes_por_hora"]
    FUENTE_VOLUMEN = f"medido: {inv['log_group_eft']['incoming_bytes']/1e6:.1f} MB en {inv['ventana_utc']['horas']} h (corrida oficial)"
else:  # Respaldo: línea base medida en la validación previa (1,1 MB cada 5 min a 6 req/s)
    BYTES_HORA_PICO = 1_098_547 * 12
    FUENTE_VOLUMEN = "medido en la validación previa: 1,1 MB / 5 min a 6 req/s"
# Perfil diario del generador (factor_horario de generar_trafico.py): horas-pico equivalentes por día
HORAS_PICO_DIA = 2 * 0.15 + 4 * 0.02 + 3 * 0.50 + 10 * 1.00 + 3 * 0.50 + 2 * 0.20  # = 13,78
GB_MES = BYTES_HORA_PICO * HORAS_PICO_DIA * 30 / 1e9                                   # ingesta mensual (cota superior)
COMPRESION = 0.20  # Supuesto: CloudWatch y la exportación a S3 almacenan comprimido (~5:1 para JSON)
TRIANGULAR_12 = sum(range(1, 13))  # = 78 meses-volumen acumulados en un año sin expiración


def escenario_a():
    """Anti-patrón: DEBUG (×3 volumen), Never Expire, 720 métricas y 1 PutMetricData por métrica por minuto."""
    gb = GB_MES * 3
    metricas = 6 * 5 * 4 * 6  # servicios × sucursales × métricas × instancias (dimensión InstanceId)
    put_calls = metricas * 60 * 24 * 30  # sin lotes: una llamada por métrica por minuto
    anual = {
        "EC2 t3.medium (24/7)": P["t3_medium_h"] * HORAS_MES * 12,
        "EBS gp3 20 GB": P["gp3_gb_mes"] * 20 * 12,
        "Logs: ingesta DEBUG": gb * P["logs_ingesta_gb"] * 12,
        "Logs: almacenamiento Never Expire (78 meses-volumen)": gb * COMPRESION * TRIANGULAR_12 * P["logs_almac_gb_mes"],
        "Métricas personalizadas (720, alta cardinalidad)": metricas * P["metrica_mes"] * 12,
        "PutMetricData sin lotes": put_calls / 1000 * P["putmetricdata_1000"] * 12,
        "Alarmas (20)": 20 * P["alarma_mes"] * 12,
        "Dashboards (6)": (6 - P["dashboards_gratis"]) * P["dashboard_mes"] * 12,
    }
    return anual


def escenario_b():
    """Piloto EFT medido: una t3.medium hospeda caso + stack; 4 métricas de filtro, 6 alarmas, 1 dashboard."""
    return {
        "EC2 t3.medium (24/7, caso + monitoreo)": P["t3_medium_h"] * HORAS_MES * 12,
        "EBS gp3 20 GB": P["gp3_gb_mes"] * 20 * 12,
        "Logs: ingesta (medida)": GB_MES * P["logs_ingesta_gb"] * 12,
        "Logs: almacenamiento 14 días": GB_MES * 14 / 30 * COMPRESION * P["logs_almac_gb_mes"] * 12,
        "Métricas de filtro (4)": 4 * P["metrica_mes"] * 12,
        "Alarmas estándar (6)": 6 * P["alarma_mes"] * 12,
        "Dashboard CloudWatch (1, dentro de los 3 gratuitos)": 0.0,
        "Logs Insights (30 GB escaneados/mes)": 30 * P["insights_gb"] * 12,
        "GetMetricData de Grafana (panel 30 s, 10 h/día)": 2 * 60 * 10 * 30 / 1000 * P["getmetricdata_1000"] * 12,
        "Live Tail (30 min/mes)": 30 * P["live_tail_min"] * 12,
        "SNS correo (capa gratuita: 1.000/mes)": 0.0,
        "AWS Budgets (2 primeros gratuitos)": 0.0,
    }


def escenario_c():
    """Producción: nodo de monitoreo t3.small dedicado; 14 días en caliente + archivo en S3 Glacier IR (costeado)."""
    gb_archivo_mes = GB_MES * COMPRESION
    return {
        "EC2 t3.small dedicado al monitoreo": P["t3_small_h"] * HORAS_MES * 12,
        "EBS gp3 30 GB (TSDB 15 días + Grafana)": P["gp3_gb_mes"] * 30 * 12,
        "Logs: ingesta (6 plataformas)": GB_MES * P["logs_ingesta_gb"] * 12,
        "Logs: almacenamiento 14 días": GB_MES * 14 / 30 * COMPRESION * P["logs_almac_gb_mes"] * 12,
        "S3 Glacier IR: archivo acumulado 12 meses (78 meses-volumen)": gb_archivo_mes * TRIANGULAR_12 * P["s3_gir_gb_mes"],
        "S3: PUT de exportaciones diarias (6 objetos/día)": 6 * 30 / 1000 * P["s3_put_1000"] * 12,
        "S3: transiciones de ciclo de vida": 6 * 30 / 1000 * P["s3_transicion_1000"] * 12,
        "Métricas agregadas por servicio (4, sin InstanceId)": 4 * P["metrica_mes"] * 12,
        "Alarmas estándar (6)": 6 * P["alarma_mes"] * 12,
        "Dashboard CloudWatch (1)": 0.0,
        "Logs Insights (30 GB escaneados/mes)": 30 * P["insights_gb"] * 12,
        "GetMetricData de Grafana": 2 * 60 * 10 * 30 / 1000 * P["getmetricdata_1000"] * 12,
        "Live Tail (30 min/mes)": 30 * P["live_tail_min"] * 12,
    }


# --------------------------------------------------------------------------- pérdidas evitables (POST-MORTEM)
PERDIDA_TOTAL_CLP, VENTANA_MIN = 154_843_440, 278
VECTORES = {  # (eventos perdidos definitivos, valor CLP por evento, ventana en el incidente, min)
    "Agenda": (272, 279_720, 278),        # 486 − 214 recuperados
    "CRM": (65, 186_480, 145),            # 40 % de 163 sin recontacto
    "Pagos": (47, 1_132_200, 160),        # 22 % de 213 pagos en exceso
}
COSTOS_OPERATIVOS = 13_425_000  # sala de crisis + call center + bonos, proporcionales a la duración del daño en agenda


def perdida_evitada(mttd, mtta=15, mitigacion=75):
    """Pérdida evitada si cada falla se detecta en mttd[v] min, se reconoce en mtta y se mitiga en `mitigacion`."""
    detalle, total = {}, 0.0
    for (v, (eventos, valor, ventana)), d in zip(VECTORES.items(), mttd):
        nueva = min(ventana, d + mtta + mitigacion)
        evitada = eventos * valor * (ventana - nueva) / ventana
        detalle[v] = (ventana, nueva, evitada)
        total += evitada
    frac_agenda = (VECTORES["Agenda"][2] - detalle["Agenda"][1]) / VECTORES["Agenda"][2]
    total += COSTOS_OPERATIVOS * frac_agenda
    return total, detalle


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mttd", nargs=3, type=float, default=[2.2, 2.5, 2.5], metavar=("AGENDA", "CRM", "PAGOS"),
                    help="MTTD medidos en minutos reales (calcular_mttd.py)")
    ap.add_argument("--verificar", action="store_true")
    a = ap.parse_args()

    esc = {"A": escenario_a(), "B": escenario_b(), "C": escenario_c()}
    tot = {k: sum(v.values()) for k, v in esc.items()}
    print(f"Volumen base: {FUENTE_VOLUMEN} → {GB_MES:.2f} GB/mes de ingesta (perfil diario {HORAS_PICO_DIA:.2f} h-pico)\n")
    for k, v in esc.items():
        print(f"Escenario {k} — USD {tot[k]:,.2f}/año (USD {tot[k]/12:,.2f}/mes)")
        for item, usd in v.items():
            print(f"   {item:<62} {usd:>10,.2f}")
        print()

    evitada, det = perdida_evitada(a.mttd)
    costo_c_clp = tot["C"] * USD_CLP
    clp_min = PERDIDA_TOTAL_CLP / VENTANA_MIN
    print("Pérdida evitable en un incidente similar (MTTD medido + MTTA 15 min + mitigación 75 min):")
    for v, (antes, despues, clp) in det.items():
        print(f"   {v:<7} ventana {antes:>3} → {despues:>5.1f} min · evitado CLP {clp:>13,.0f}")
    print(f"   Total con costos operativos proporcionales: CLP {evitada:,.0f} (USD {evitada/USD_CLP:,.0f})\n")
    print(f"Costo anual escenario C: USD {tot['C']:,.2f} = CLP {costo_c_clp:,.0f}")
    print(f"Punto de equilibrio: {costo_c_clp/clp_min:.2f} min de incidente (pérdida promedio CLP {clp_min:,.0f}/min)")
    print(f"ROI con un solo incidente similar al año: {(evitada - costo_c_clp)/costo_c_clp*100:,.0f} %")
    print(f"Razón beneficio/costo: {evitada/costo_c_clp:,.0f} : 1\n")

    print("Sensibilidad (escenario C, MTTA y mitigación ±50 %):")
    filas_sens = []
    for nombre, mtta, mit in [("pesimista", 22.5, 112.5), ("base", 15, 75), ("optimista", 7.5, 37.5)]:
        ev, _ = perdida_evitada(a.mttd, mtta, mit)
        filas_sens.append((nombre, mtta, mit, ev))
        print(f"   {nombre:<10} MTTA {mtta:>5.1f} · mitigación {mit:>6.1f} → evitado CLP {ev:>13,.0f} · ROI {(ev-costo_c_clp)/costo_c_clp*100:>9,.0f} %")

    with open(AQUI / "resumen_costos_12m.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["escenario", "componente", "usd_anual"])
        for k, v in esc.items():
            for item, usd in v.items():
                w.writerow([k, item, f"{usd:.4f}"])
            w.writerow([k, "TOTAL", f"{tot[k]:.4f}"])
        w.writerow([])
        w.writerow(["sensibilidad", "mtta_min", "mitigacion_min", "perdida_evitada_clp"])
        for n, mtta, mit, ev in filas_sens:
            w.writerow([n, mtta, mit, round(ev)])

    if a.verificar:
        assert TRIANGULAR_12 == 78
        assert abs(HORAS_PICO_DIA - 13.78) < 1e-9
        assert sum(e * v for e, v, _ in VECTORES.values()) + COSTOS_OPERATIVOS == PERDIDA_TOTAL_CLP, "suma del post-mortem"
        assert round(clp_min) == 556_991
        assert tot["A"] > tot["B"] > 0 and tot["C"] > 0
        print("\nVERIFICACIÓN OK: 78 meses-volumen, 13,78 h-pico/día, suma del post-mortem = CLP 154.843.440, CLP 556.991/min")


if __name__ == "__main__":
    main()
