#!/usr/bin/env bash
# Gera os ícones do app a partir de icons-src/{dark,light}.png (sem alfa):
#   Resources/AppIconDark.png, Resources/AppIconLight.png  (1024 px, com alfa, cantos transparentes)
#   Resources/AppIcon.icns                                 (variante escura = padrão)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SRC="$ROOT/icons-src"
RES="$ROOT/Resources"
WORK="$ROOT/build/icons"
mkdir -p "$WORK" "$RES"

[ -f "$SRC/dark.png" ] && [ -f "$SRC/light.png" ] || { echo "erro: faltam icons-src/dark.png e icons-src/light.png" >&2; exit 1; }

echo "==> compilando o utilitário de recorte"
swiftc -O "$ROOT/scripts/tools/icon-cutter.swift" -o "$WORK/icon-cutter"

echo "==> recortando as variantes (máscara de superelipse)"
echo "[escura]"; "$WORK/icon-cutter" "$SRC/dark.png"  "$RES/AppIconDark.png"
echo "[clara]";  "$WORK/icon-cutter" "$SRC/light.png" "$RES/AppIconLight.png" --inset 8   # a sombra projetada da variante clara invade a borda medida

echo "==> gerando AppIcon.iconset a partir da variante escura"
SET="$WORK/AppIcon.iconset"
rm -rf "$SET"; mkdir -p "$SET"
make() { sips -z "$2" "$2" "$RES/AppIconDark.png" --out "$SET/$1" >/dev/null; }
make icon_16x16.png 16;      make icon_16x16@2x.png 32
make icon_32x32.png 32;      make icon_32x32@2x.png 64
make icon_128x128.png 128;   make icon_128x128@2x.png 256
make icon_256x256.png 256;   make icon_256x256@2x.png 512
make icon_512x512.png 512;   make icon_512x512@2x.png 1024

iconutil -c icns "$SET" -o "$RES/AppIcon.icns"
echo "==> verificação"
for f in AppIconDark.png AppIconLight.png; do
  echo "$f: $(sips -g pixelWidth -g pixelHeight -g hasAlpha "$RES/$f" | tail -3 | tr -s ' \n' ' ')"
done
ls -la "$RES/AppIcon.icns"
