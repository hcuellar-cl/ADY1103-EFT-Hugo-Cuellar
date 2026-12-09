#!/usr/bin/env bash
# =============================================================================
# medir_linea_base.sh — Conteos por minuto de las señales de alarma en una ventana sana (Logs Insights)
# Uso: ./scripts/medir_linea_base.sh <inicio ISO-8601> <fin ISO-8601>
# Sirve para fijar umbrales entre la línea base medida y el valor en falla, en vez de suponerlos.
# =============================================================================
set -euo pipefail
INICIO=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "${1:?inicio}" +%s 2>/dev/null || date -u -d "$1" +%s)  # macOS o Linux
FIN=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "${2:?fin}" +%s 2>/dev/null || date -u -d "$2" +%s)
LG="${LOG_GROUP:-/andysmotors/eft/plataformas}"
# Pares nombre|consulta (sin arreglos asociativos: compatible con el bash 3.2 de macOS)
CONSULTAS=(
  'pagos_totales|filter servicio = "pagos" and mensaje = "peticion atendida" and ruta = "/api/pagos" | stats count(*) as n by bin(1m)'
  'pagos_402|filter servicio = "pagos" and mensaje = "peticion atendida" and status = 402 | stats count(*) as n by bin(1m)'
  'pagos_lentos|filter servicio = "pagos" and mensaje = "peticion atendida" and duracion_ms > 3000 | stats count(*) as n by bin(1m)'
  'agendas_solicitadas|filter servicio = "agenda" and mensaje = "peticion atendida" and metodo = "POST" | stats count(*) as n by bin(1m)'
  'agendas_descartadas|filter mensaje = "agendamiento descartado sin persistir" | stats count(*) as n by bin(1m)'
)
for par in "${CONSULTAS[@]}"; do
  k="${par%%|*}"; consulta="${par#*|}"
  ID=$(aws logs start-query --log-group-name "$LG" --start-time "$INICIO" --end-time "$FIN" --query-string "$consulta" --query queryId --output text)
  until [ "$(aws logs get-query-results --query-id "$ID" --query status --output text)" = "Complete" ]; do sleep 1; done
  aws logs get-query-results --query-id "$ID" --output json | python3 -c "
import json, sys, statistics
filas = [int(c['value']) for r in json.load(sys.stdin)['results'] for c in r if c['field'] == 'n']
media = statistics.mean(filas) if filas else 0
print(f'{sys.argv[1]:<22} minutos={len(filas):>2}  media/min={media:6.1f}  max/min={max(filas) if filas else 0:>4}')" "$k"
done
