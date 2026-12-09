#!/usr/bin/env bash
# =============================================================================
# capturar_ventana.sh — Captura nativa (Retina) de la ventana completa de una app de macOS, sin sombra
# Uso: ./scripts/capturar_ventana.sh "Microsoft Edge" evidencias/capturas/14_cw_dashboard_unificado.png
# =============================================================================
set -euo pipefail
APP="${1:?nombre de la app, p. ej. \"Microsoft Edge\"}"; OUT="${2:?archivo PNG de salida}"
# CGWindowID de la ventana principal (capa 0) de la app, vía JXA + CoreGraphics
WID=$(osascript -l JavaScript -e "ObjC.import('CoreGraphics');
  const l=ObjC.castRefToObject(\$.CGWindowListCopyWindowInfo(\$.kCGWindowListOptionOnScreenOnly|\$.kCGWindowListExcludeDesktopElements,0)).js;
  const w=l.find(x=>x.js.kCGWindowOwnerName&&x.js.kCGWindowOwnerName.js==='$APP'&&x.js.kCGWindowLayer.js===0); w?String(w.js.kCGWindowNumber.js):''")
[ -n "$WID" ] || { echo "No hay ventana visible de $APP" >&2; exit 1; }
screencapture -o -x -t png -l"$WID" "$OUT"   # -o sin sombra · -x sin sonido · -l ventana por ID
echo "$OUT ($(sips -g pixelWidth -g pixelHeight "$OUT" | awk '/pixel/{printf "%s ", $2}')px) · $(date -u +%FT%TZ)"
