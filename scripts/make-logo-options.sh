#!/usr/bin/env bash
# Empacota os recortes fornecidos como ícones com a mesma margem/forma do app.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
mkdir -p build/icons
swiftc -O scripts/tools/icon-cutter.swift -o build/icons/icon-cutter
build/icons/icon-cutter icons-src/options/color-light.png Resources/LogoColorLight.png --left 192 --top 203 --side 866 --inset 3
build/icons/icon-cutter icons-src/options/color-dark.png Resources/LogoColorDark.png --left 163 --top 169 --side 927 --inset 3
build/icons/icon-cutter icons-src/options/purple.png Resources/LogoPurple.png --left 145 --top 156 --side 957 --inset 6
