#!/usr/bin/env bash
# Compila (release, arm64), monta build/LaunchPad.app e assina.
#   scripts/build-app.sh
# Assinatura: usa a identidade "LaunchPad Dev" do Keychain se existir (mantém as permissões entre builds);
# senão cai para assinatura ad-hoc e avisa (ad-hoc muda a cada build e o macOS zera Acessibilidade/Acesso Total ao Disco).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="LaunchPad"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"
IDENTITY_NAME="LaunchPad Dev"

# 1. ícones (só se faltarem; para refazer, rode scripts/make-icons.sh)
if [ ! -f Resources/AppIcon.icns ] || [ ! -f Resources/AppIconDark.png ] || [ ! -f Resources/AppIconLight.png ]; then
  echo "==> gerando ícones"
  scripts/make-icons.sh
fi

if [ ! -f Resources/LogoColorLight.png ] || [ ! -f Resources/LogoColorDark.png ] || [ ! -f Resources/LogoPurple.png ]; then
  scripts/make-logo-options.sh
fi

# 2. compilar
echo "==> swift build -c release --arch arm64"
LOG="$(mktemp -t launchpad-build)"
if ! swift build -c release --arch arm64 --product "$APP_NAME" >"$LOG" 2>&1; then
  grep -v "ld: warning: search path" "$LOG" >&2 || true
  echo "erro: a compilação falhou" >&2
  rm -f "$LOG"; exit 1
fi
grep -E "warning:|error:" "$LOG" | grep -v "ld: warning: search path" || true
rm -f "$LOG"
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path 2>/dev/null | tail -1)"
BIN="$BIN_DIR/$APP_NAME"
[ -x "$BIN" ] || { echo "erro: binário não encontrado em $BIN" >&2; exit 1; }

# 3. montar o .app
echo "==> montando $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/LogoColorLight.png Resources/LogoColorDark.png Resources/LogoPurple.png Resources/AppIcon.icns Resources/AppIconDark.png Resources/AppIconLight.png "$APP/Contents/Resources/"
cp -R Resources/pt-BR.lproj "$APP/Contents/Resources/"
printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# Dock tile: updates the pinned icon without changing the app's signature or Dock policy.
PLUGIN="$APP/Contents/PlugIns/LaunchPadDockTile.bundle"
mkdir -p "$PLUGIN/Contents/MacOS"
cp Plugins/DockTile/Info.plist "$PLUGIN/Contents/Info.plist"
xcrun clang -arch arm64 -mmacosx-version-min=26.0 -O2 -fobjc-arc -bundle \
  -framework Cocoa Plugins/DockTile/DockTilePlugin.m -o "$PLUGIN/Contents/MacOS/LaunchPadDockTile"

# 4. assinar
if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$IDENTITY_NAME\""; then
  echo "==> assinando com a identidade \"$IDENTITY_NAME\""
  codesign --force --sign "$IDENTITY_NAME" --timestamp=none "$PLUGIN"
  codesign --force --sign "$IDENTITY_NAME" --timestamp=none "$APP"
else
  echo "AVISO: identidade \"$IDENTITY_NAME\" não encontrada; usando assinatura ad-hoc."
  echo "       Permissões (Acessibilidade etc.) serão zeradas a cada build. Veja o plano, seção 3.4."
  codesign --force --sign - --timestamp=none "$PLUGIN"
  codesign --force --sign - --timestamp=none "$APP"
fi
codesign --verify --strict "$APP"
echo "==> pronto: $APP"
