#!/usr/bin/env python3
"""calcular_mttd.py — MTTD medido por falla: bitácora de simular_incidente.py + historial real de alarmas.

Uso:
    aws cloudwatch describe-alarm-history --history-item-type StateUpdate --start-date <inicio> \
        --max-items 200 --output json > evidencias/simulacion/historial_alarmas.json
    python3 scripts/calcular_mttd.py evidencias/simulacion/bitacora_incidente_*.csv evidencias/simulacion/historial_alarmas.json

Para cada falla se toma el primer paso OK→ALARM de su alarma posterior al ON de la bitácora.
Se informan dos lecturas: minutos reales (lo que tardaría en producción, porque CloudWatch evalúa en tiempo real)
y su equivalente en el reloj simulado ×6 (lectura conservadora frente a las 3 h 08 min del post-mortem).
"""
import csv, json, sys
from datetime import datetime, timezone

ALARMA_POR_FALLA = {  # Falla del script → alarma de CloudWatch que la detecta
    "agenda_silenciosa": "AndysMotors-Agenda-Descartados-Critico",
    "crm_huerfano": "AndysMotors-CRM-Oportunidades-Huerfanas",
    "gateway_rechazos": "AndysMotors-Pagos-Rechazos-Anomalos",
    "gateway_lento": "AndysMotors-Pagos-Latencia-Proveedor",
    "db_lenta": None,  # Se detecta en Grafana (p95 > 0,8 s, alerta temprana EP1); no tiene alarma propia en CloudWatch
}
VELOCIDAD, MTTD_POSTMORTEM_MIN = 6, 188


def ts(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00")).astimezone(timezone.utc)


def main(bitacora, historial):
    eventos = list(csv.DictReader(open(bitacora, encoding="utf-8")))
    hist = json.load(open(historial))["AlarmHistoryItems"]
    transiciones = sorted((ts(h["Timestamp"]), h["AlarmName"], h["HistorySummary"]) for h in hist)
    print("| Falla | ON (UTC, bitácora) | Alarma | ALARM (UTC) | OFF (UTC) | OK (UTC) | MTTD real | Equivalente ×6 |")
    print("|---|---|---|---|---|---|---:|---:|")
    for falla, alarma in ALARMA_POR_FALLA.items():
        on = next((ts(e["hora_real_utc"]) for e in eventos if e["escenario"] == falla and e["accion"] == "ON"), None)
        off = next((ts(e["hora_real_utc"]) for e in eventos if e["escenario"] == falla and e["accion"] == "OFF"), None)
        if on is None:
            continue
        if alarma is None:
            print(f"| `{falla}` | {on:%H:%M:%S} | Grafana p95 > 0,8 s | ver GIF | {off:%H:%M:%S} | — | — | — |")
            continue
        t_alarm = next((t for t, n, s in transiciones if n == alarma and t >= on and "to ALARM" in s), None)
        t_ok = next((t for t, n, s in transiciones if n == alarma and off and t >= off and "to OK" in s), None)
        mttd = (t_alarm - on).total_seconds() / 60 if t_alarm else None
        print(f"| `{falla}` | {on:%H:%M:%S} | `{alarma}` | {t_alarm:%H:%M:%S} | {off:%H:%M:%S} | {t_ok:%H:%M:%S} | "
              f"{mttd:.1f} min | {mttd * VELOCIDAD:.0f} min |" if t_alarm and t_ok else
              f"| `{falla}` | {on:%H:%M:%S} | `{alarma}` | {t_alarm or 'sin ALARM'} | {off} | {t_ok or 'sin OK'} | — | — |")
    print(f"\nReferencia: MTTD del post-mortem = {MTTD_POSTMORTEM_MIN} min (3 h 08 min), sin alertas automáticas.")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
