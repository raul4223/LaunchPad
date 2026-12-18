#!/usr/bin/env bash
# Copia build/LaunchPad.app para /Applications (encerrando a instância em execução) e abre.
# Só rode quando quiser instalar de verdade.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/LaunchPad.app"
DEST="/Applications/LaunchPad.app"

[ -d "$SRC" ] || { echo "erro: $SRC não existe; rode scripts/build-app.sh primeiro." >&2; exit 1; }

if pgrep -x LaunchPad >/dev/null 2>&1; then
  echo "==> encerrando o LaunchPad em execução"
  osascript -e 'tell application id "dev.raul.launchpad" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x LaunchPad >/dev/null 2>&1 || break; sleep 0.3; done
  pgrep -x LaunchPad >/dev/null 2>&1 && pkill -x LaunchPad || true
fi

echo "==> copiando para $DEST"
rm -rf "$DEST"
ditto "$SRC" "$DEST"
echo "==> atualizando a extensão do ícone fixado no Dock"
DOCK_REFRESH="$(swift "$ROOT/scripts/tools/refresh-dock-tile.swift")"
if [ -n "$DOCK_REFRESH" ]; then
  echo "$DOCK_REFRESH"
  killall Dock || true
fi
echo "==> abrindo"
open "$DEST"
echo "AVISO: se o LaunchOS estiver aberto, os dois disputam o atalho ⌥Espaço. Escolha qual deixar ativo."
