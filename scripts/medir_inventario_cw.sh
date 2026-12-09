#!/usr/bin/env bash
# =============================================================================
# medir_inventario_cw.sh — Inventario MEDIDO de la telemetría en CloudWatch (no supuesto)
# Uso: ./scripts/medir_inventario_cw.sh <inicio ISO-8601> <fin ISO-8601> > costos/inventario_medido.json
# Incluye los recursos heredados de evaluaciones anteriores (EP4) para separar lo nuevo de lo existente.
# =============================================================================
set -euo pipefail
INICIO="${1:?inicio ISO-8601, p. ej. 2026-12-09T17:21:00Z}"   # Ventana de medición (corrida oficial)
FIN="${2:?fin ISO-8601}"
LG="${LOG_GROUP:-/andysmotors/eft/plataformas}"                 # Log Group de la EFT
REGION="${AWS_REGION:-us-east-1}"

suma() {  # suma() <namespace> <metrica> <dimension=valor>: total de la métrica en la ventana
  aws cloudwatch get-metric-statistics --region "$REGION" --namespace "$1" --metric-name "$2" \
    --dimensions "Name=${3%%=*},Value=${3#*=}" --start-time "$INICIO" --end-time "$FIN" \
    --period 3600 --statistics Sum --query 'sum(Datapoints[].Sum)' --output text
}

python3 - "$INICIO" "$FIN" "$LG" \
  "$(suma AWS/Logs IncomingBytes "LogGroupName=$LG")" \
  "$(suma AWS/Logs IncomingLogEvents "LogGroupName=$LG")" \
  "$(aws logs describe-log-groups --region "$REGION" --log-group-name-prefix /andysmotors --output json)" \
  "$(aws cloudwatch list-metrics --region "$REGION" --namespace AndysMotors/Negocio --output json)" \
  "$(aws cloudwatch describe-alarms --region "$REGION" --alarm-name-prefix AndysMotors- --query 'MetricAlarms[].[AlarmName,StateValue]' --output json)" \
  "$(aws cloudwatch list-dashboards --region "$REGION" --query 'DashboardEntries[].DashboardName' --output json)" <<'PY'
import json, sys, re
from datetime import datetime
ini, fin, lg, bytes_, eventos, grupos, metricas, alarmas, dashboards = sys.argv[1:10]
horas = (datetime.fromisoformat(fin.replace("Z", "+00:00")) - datetime.fromisoformat(ini.replace("Z", "+00:00"))).total_seconds() / 3600
b = float(bytes_ if bytes_ not in ("None", "") else 0); e = float(eventos if eventos not in ("None", "") else 0)
salida = {
    "ventana_utc": {"inicio": ini, "fin": fin, "horas": round(horas, 3)},
    "log_group_eft": {"nombre": lg, "incoming_bytes": b, "incoming_log_events": e,
                      "bytes_por_hora": round(b / horas) if horas else None,
                      "bytes_por_evento": round(b / e, 1) if e else None},
    "log_groups_andysmotors": [{"nombre": g["logGroupName"], "retencion_dias": g.get("retentionInDays", "Never Expire"),
                                "stored_bytes": g.get("storedBytes", 0)} for g in json.loads(grupos)["logGroups"]],
    "metricas_personalizadas": sorted({m["MetricName"] for m in json.loads(metricas)["Metrics"]}),
    "alarmas_andysmotors": json.loads(alarmas),
    "dashboards": json.loads(dashboards),
}
print(re.sub(r"\b\d{12}\b", "<ACCOUNT_ID>", json.dumps(salida, ensure_ascii=False, indent=2)))
PY
