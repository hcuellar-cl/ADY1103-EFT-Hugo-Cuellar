#!/usr/bin/env bash
# =============================================================================
# convertir_gif.sh — Video de OBS (.mp4/.mkv) → GIF nítido y liviano para el README y la presentación
# Uso: ./scripts/convertir_gif.sh <video> <salida.gif> [inicio_s] [duracion_s] [fps] [ancho]
# =============================================================================
set -euo pipefail
IN="${1:?video de entrada}"; OUT="${2:?gif de salida}"
SS="${3:-0}"; DUR="${4:-60}"           # Tramo del video a convertir (segundos)
FPS="${5:-6}"; ANCHO="${6:-1600}"      # 6 fps y 1600 px: legible y bajo 12 MB para tramos de ~1 min
PAL="$(mktemp -t paleta).png"
# 1) Paleta optimizada para el tramo (stats_mode=diff prioriza lo que cambia: las curvas de los paneles)
ffmpeg -v error -y -ss "$SS" -t "$DUR" -i "$IN" -vf "fps=$FPS,scale=$ANCHO:-1:flags=lanczos,palettegen=stats_mode=diff" "$PAL"
# 2) GIF con la paleta y tramado bayer (menos ruido que el tramado por defecto)
ffmpeg -v error -y -ss "$SS" -t "$DUR" -i "$IN" -i "$PAL" -lavfi "fps=$FPS,scale=$ANCHO:-1:flags=lanczos[x];[x][1:v]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" "$OUT"
rm -f "$PAL"
echo "$OUT: $(du -h "$OUT" | cut -f1)"   # Verificar que quede bajo ~12 MB (GitHub advierte sobre 50 MB)
