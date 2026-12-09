#!/usr/bin/env bash
# Testa no Linux a lógica pura do app iOS (App/Model: layouts, saves, biblioteca, analógico, conquistas...).
# Precisa do compilador Swift (swiftc). Use SWIFTC=/caminho/swiftc para indicar outro.
set -euo pipefail
cd "$(dirname "$0")/.."
SWIFTC="${SWIFTC:-swiftc}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
"$SWIFTC" -O -o "$OUT/layout_tests" \
  App/Model/ControlsLayout.swift App/Model/LayoutRepository.swift App/Model/QuickSlots.swift App/Model/ControllerMapping.swift App/Model/SaveOps.swift App/Model/LibraryQuery.swift App/Model/AnalogStick.swift App/Model/AppPaths.swift App/Model/AchievementsModel.swift \
  Tests/LayoutTests/KeyStub.swift Tests/LayoutTests/main.swift
"$OUT/layout_tests"
