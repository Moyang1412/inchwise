#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MACOS_DIR="$ROOT/macos"
FAIL=0

echo "[lint] Running deterministic guardrails on $MACOS_DIR..."

# 1. Pure Core files must never import AppKit / AVKit / AVFoundation (directory/layer isolation).
for f in "$MACOS_DIR"/Core/*.swift; do
  if grep -nE '^import (AppKit|AVKit|AVFoundation)\b' "$f" >/dev/null 2>&1; then
    echo "LINT FAIL [layer-boundary]: $(basename "$f") imports UI/AV framework. Keep UI/AV dependencies out of macos/Core/." >&2
    FAIL=1
  fi
done

ALL_SWIFT=("$MACOS_DIR"/*/*.swift)

# 2. Prevent asyncAfter/Timer UI layout band-aids.
if grep -rnE 'DispatchQueue\.main\.asyncAfter|Timer\.scheduledTimer' "${ALL_SWIFT[@]}" >/dev/null 2>&1; then
  echo "LINT FAIL [no-timer-bandaid]: Found asyncAfter/scheduledTimer in macos/*. Fix layout/state synchronously or use AVPlayer observation instead." >&2
  grep -rnE 'DispatchQueue\.main\.asyncAfter|Timer\.scheduledTimer' "${ALL_SWIFT[@]}" >&2
  FAIL=1
fi

# 3. Prevent stale brand leaks in user-facing UI titles (Data directory "MediaWorkbench" in WorkspaceStore & error domains are exempted).
STALE_UI_MATCHES=$(grep -rnE '"(Media Workbench|MDeck|关于 MDeck|退出 MDeck|自媒体工作台)"' "${ALL_SWIFT[@]}" | grep -v 'WorkspaceStore' || true)
if [ -n "$STALE_UI_MATCHES" ]; then
  echo "LINT FAIL [brand-consistency]: Found legacy brand string in UI:" >&2
  echo "$STALE_UI_MATCHES" >&2
  FAIL=1
fi

# 4. Prevent frozen .cgColor assignments outside ThemeTokens.swift (guarantees live Light/Dark Appearance switching).
FROZEN_CGCOLOR=$(grep -rnE 'layer\?\.(backgroundColor|borderColor)\s*=' "$MACOS_DIR"/UI "$MACOS_DIR"/App | grep -v 'ThemeTokens.swift' || true)
if [ -n "$FROZEN_CGCOLOR" ]; then
  echo "LINT FAIL [appearance-safety]: Found frozen layer.backgroundColor/borderColor assignment outside ThemeTokens.swift. Use ThemedGlassCard / ThemedLayerView / updateLayer() instead:" >&2
  echo "$FROZEN_CGCOLOR" >&2
  FAIL=1
fi

# 5. Enforce universal 600-line module ceiling across all Swift files (zero monolith exceptions).
for swift_file in "${ALL_SWIFT[@]}"; do
  rel="${swift_file#"$MACOS_DIR"/}"
  lines=$(wc -l < "$swift_file" | tr -d ' ')
  if [ "$lines" -gt 600 ]; then
    echo "LINT FAIL [file-size-ceiling]: $rel has $lines lines (limit 600). Split into focused modules." >&2
    FAIL=1
  fi
done

# 6. Bundle check when --bundle passed
if [ "${1:-}" = "--bundle" ]; then
  BUNDLE_PATH="${2:-$ROOT/dist/CutLoom.app}"
  if [ ! -f "$BUNDLE_PATH/Contents/Resources/AppIcon.icns" ] || [ ! -f "$BUNDLE_PATH/Contents/Resources/AppIcon-Dark.icns" ]; then
    echo "LINT FAIL [bundle-icon]: $BUNDLE_PATH missing light/dark AppIcon .icns in Contents/Resources" >&2
    FAIL=1
  fi
  if [ ! -x "$BUNDLE_PATH/Contents/MacOS/CutLoom" ]; then
    echo "LINT FAIL [bundle-exec]: $BUNDLE_PATH missing executable CutLoom" >&2
    FAIL=1
  fi
fi

if [ "$FAIL" -ne 0 ]; then
  exit 1
fi

echo "[lint] PASS"
