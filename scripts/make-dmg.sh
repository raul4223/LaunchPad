#!/usr/bin/env bash
# Gera dist/LaunchPad-<versão>.dmg a partir de build/LaunchPad.app (rode scripts/build-app.sh antes).
# O DMG traz o app e um atalho para /Applications: basta arrastar.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/LaunchPad.app"
[ -d "$APP" ] || { echo "erro: $APP não existe; rode scripts/build-app.sh primeiro." >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
OUT="$ROOT/dist"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$OUT"
ditto "$APP" "$STAGE/LaunchPad.app"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/LaunchPad-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "LaunchPad $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
shasum -a 256 "$DMG" | tee "$DMG.sha256"
echo "==> pronto: $DMG"
