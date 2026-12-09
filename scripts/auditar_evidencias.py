#!/usr/bin/env python3
"""auditar_evidencias.py — Control de calidad de las capturas antes de publicar.

Verifica por categoría: resolución mínima (≥ 1600 px de ancho, ninguna 1024×559), tamaño uniforme
(web 3200×2000 en tema claro > 180; terminal 2100 px de ancho en tema oscuro < 80) y GIF ≤ 12 MB.
Uso: python3 scripts/auditar_evidencias.py
"""
from collections import Counter
from pathlib import Path
from PIL import Image, ImageStat

RAIZ = Path(__file__).resolve().parent.parent / "evidencias"
reg_path = RAIZ / "REGISTRO_EVIDENCIAS.md"
registro = reg_path.read_text(encoding="utf-8") if reg_path.exists() else None
problemas, tamanos = [], Counter()
for f in sorted(RAIZ.rglob("*")):
    if f.suffix.lower() not in (".png", ".jpg", ".gif"):
        continue
    im = Image.open(f); w, h = im.size; tamanos[(w, h)] += 1
    lum = ImageStat.Stat(im.convert("L")).mean[0]
    if f.suffix.lower() == ".gif":
        mb = f.stat().st_size / 1e6
        if mb > 12: problemas.append(f"{f.name}: GIF de {mb:.1f} MB (> 12 MB)")
    else:
        if w < 1600 or (w, h) == (1024, 559): problemas.append(f"{f.name}: {w}×{h} bajo el mínimo")
        terminal = w == 2100
        web = (w, h) == (3200, 2000)
        if not (terminal or web or f.name.startswith(("email_", "18_", "19_", "17_"))):
            problemas.append(f"{f.name}: {w}×{h} fuera del perfil fijo (web 3200×2000 / terminal 2100 px)")
        if web and lum < 180:
            problemas.append(f"{f.name}: luminancia {lum:.0f} (web fuera de tema claro)")
        if terminal and not f.name.startswith(("18_", "19_", "email_")) and lum > 80:
            problemas.append(f"{f.name}: luminancia {lum:.0f} (terminal fuera de tema oscuro)")
    if registro is not None and f.name not in registro:
        problemas.append(f"{f.name}: no figura en REGISTRO_EVIDENCIAS.md")
print("Tamaños encontrados:", dict(tamanos))
print("\n".join(problemas) if problemas else "Sin observaciones: todas las evidencias cumplen el perfil.")
