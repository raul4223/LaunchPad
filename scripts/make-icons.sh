#!/usr/bin/env bash
# Gera os ícones do app a partir de icons-src/lp/{light,dark}.jpg (logo LP, fundo branco com sombra):
#   Resources/LogoLPLight.png, Resources/LogoLPDark.png  (1024 px, com alfa, cantos transparentes)
#   Resources/AppIcon.icns                               (ícone do Finder: variante escura)
# No Dock, o app troca entre a clara e a escura em tempo de execução (Ajustes → Aparência → Variação).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
SRC="$ROOT/icons-src/lp"
RES="$ROOT/Resources"
WORK="$ROOT/build/icons"
mkdir -p "$WORK" "$RES"
[ -f "$SRC/dark.jpg" ] && [ -f "$SRC/light.jpg" ] || { echo "erro: faltam icons-src/lp/dark.jpg e light.jpg" >&2; exit 1; }

echo "==> compilando o utilitário de recorte"
swiftc -O "$ROOT/scripts/tools/icon-cutter.swift" -o "$WORK/icon-cutter"

echo "==> recortando as variantes (bordas informadas: o fundo é branco com sombra)"
for v in dark light; do sips -s format png "$SRC/$v.jpg" --out "$WORK/lp-$v.png" >/dev/null; done
"$WORK/icon-cutter" "$WORK/lp-dark.png"  "$RES/LogoLPDark.png"  --left 410 --top 416 --side 1226 --inset 8
"$WORK/icon-cutter" "$WORK/lp-light.png" "$RES/LogoLPLight.png" --left 410 --top 416 --side 1226 --inset 8

echo "==> gerando AppIcon.icns a partir da variante escura"
SET="$WORK/AppIcon.iconset"
rm -rf "$SET"; mkdir -p "$SET"
make() { sips -z "$2" "$2" "$RES/LogoLPDark.png" --out "$SET/$1" >/dev/null; }
make icon_16x16.png 16;      make icon_16x16@2x.png 32
make icon_32x32.png 32;      make icon_32x32@2x.png 64
make icon_128x128.png 128;   make icon_128x128@2x.png 256
make icon_256x256.png 256;   make icon_256x256@2x.png 512
make icon_512x512.png 512;   make icon_512x512@2x.png 1024
iconutil -c icns "$SET" -o "$RES/AppIcon.icns"
ls -la "$RES/AppIcon.icns" "$RES/LogoLPLight.png" "$RES/LogoLPDark.png"
