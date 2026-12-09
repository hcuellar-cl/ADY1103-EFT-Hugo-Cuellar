#!/usr/bin/env bash
# =============================================================================
# auditar_tags.sh — Auditoría del etiquetado FinOps con la Resource Groups Tagging API
# Uso: ./scripts/auditar_tags.sh > costos/auditoria_tags.txt
# Requiere credenciales del Learner Lab en el entorno (AWS_PROFILE / AWS_SHARED_CREDENTIALS_FILE).
# =============================================================================
set -euo pipefail                                   # Falla ante errores y variables no definidas

REGION="${AWS_REGION:-us-east-1}"                   # Región del despliegue
CLAVES=(Entorno Responsable CentroDeCostos Proyecto Plataforma Sucursal)  # Taxonomía de 6 claves obligatorias
REDACTAR='s/[0-9]{12}/<ACCOUNT_ID>/g'               # El ID de cuenta no se publica en el repositorio

echo "# Auditoría de etiquetas — $(date -u +%FT%TZ) — región $REGION"
echo
echo "## 1. Recursos del proyecto (Proyecto = AndysMotors-*) con sus 6 claves"
# get-resources devuelve todos los recursos etiquetados; se filtra por la clave Proyecto
JSON=$(aws resourcegroupstaggingapi get-resources --region "$REGION" \
  --tag-filters Key=Proyecto,Values=AndysMotors-Core,AndysMotors-Observabilidad,AndysMotors-Pagos \
  --query 'ResourceTagMappingList[].[ResourceARN, Tags]' --output json)
python3 - "$(IFS=,; echo "${CLAVES[*]}")" "$JSON" <<'PY' | sed -E "$REDACTAR"
import json, sys
claves = sys.argv[1].split(",")                      # Las 6 claves obligatorias de la taxonomía
filas = json.loads(sys.argv[2])
fmt = "{:<3}{:<41}{:<18}{:<19}{:<12}{}"              # Columnas que caben en una terminal de 110 caracteres
print(fmt.format("", "RECURSO", "CENTRO DE COSTOS", "RESPONSABLE", "PLATAFORMA", "PROYECTO"))
incompletos = 0
for arn, tags in sorted(filas, key=lambda f: f[0]):
    t = {x["Key"]: x["Value"] for x in tags}
    faltan = [c for c in claves if c not in t]      # Claves de la taxonomía ausentes en el recurso
    incompletos += bool(faltan)
    recurso = arn.split(":", 5)[-1].replace("log-group:", "logs:").replace("alarm:AndysMotors-", "alarm:")[:40]
    print(fmt.format("OK" if not faltan else "!!", recurso, t.get("CentroDeCostos", "-"), t.get("Responsable", "-"),
                     t.get("Plataforma", "-"), t.get("Proyecto", "-").replace("AndysMotors-", "")))
    if faltan:
        print("   faltan:", ", ".join(faltan))
print(f"\nTotal: {len(filas)} recursos etiquetados · {incompletos} con claves faltantes de la taxonomía (6 claves)")
PY

echo
echo "## 2. Recursos EFT SIN la clave Proyecto (deben ser 0)"
# Recorre los tipos creados por el Terraform de la EFT y busca los que no tengan la clave Proyecto
for ARN in $(aws resourcegroupstaggingapi get-resources --region "$REGION" \
              --resource-type-filters ec2:instance ec2:volume ec2:network-interface ec2:security-group logs:log-group sns:topic cloudwatch:alarm \
              --query 'ResourceTagMappingList[?!(Tags[?Key==`Proyecto`])].ResourceARN' --output text); do
  echo "SIN_PROYECTO | $ARN"
done | sed -E "$REDACTAR" | grep -E "eft|andys-alertas|AndysMotors-(Agenda-Desc|CRM|Pagos|Logs|FinOps-Ingesta)" || echo "0 recursos EFT sin etiquetar"

echo
echo "## 3. Distribución por centro de costos (showback)"
aws resourcegroupstaggingapi get-tag-values --region "$REGION" --key CentroDeCostos --output text | tr '\t' '\n' | sed '/^TAGVALUES$/d'
