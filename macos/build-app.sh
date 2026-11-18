#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/macos/.build"
STAGE_APP="$ROOT/macos/.build-app.$$"
OUT_DIR="${CUTLOOM_DIST_DIR:-$ROOT/dist-next}"
APP="$OUT_DIR/CutLoom.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

cleanup_build() {
  rm -rf "$STAGE_APP"
}
trap cleanup_build EXIT

rm -rf "$BUILD_DIR" "$STAGE_APP"
mkdir -p "$BUILD_DIR" "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources" "$OUT_DIR"

DEV_MODE=0
if [ "${1:-}" = "--dev" ]; then
  DEV_MODE=1
fi

SOURCES=(
  "$ROOT"/macos/Core/*.swift
  "$ROOT"/macos/Services/*.swift
  "$ROOT"/macos/UI/*.swift
  "$ROOT"/macos/App/*.swift
)
OPT_FLAG="-O"
if [ "$DEV_MODE" -eq 1 ]; then
  OPT_FLAG="-Onone"
fi

swiftc \
  -sdk "$SDK" \
  -target arm64-apple-macosx13.0 \
  -parse-as-library \
  "$OPT_FLAG" \
  -framework AppKit \
  -framework AVFoundation \
  -framework AVKit \
  -framework CryptoKit \
  -o "$BUILD_DIR/MediaWorkbench-arm64" \
  "${SOURCES[@]}"

if [ "$DEV_MODE" -eq 1 ]; then
  cp "$BUILD_DIR/MediaWorkbench-arm64" "$BUILD_DIR/MediaWorkbench"
elif swiftc \
  -sdk "$SDK" \
  -target x86_64-apple-macosx13.0 \
  -parse-as-library \
  -O \
  -framework AppKit \
  -framework AVFoundation \
  -framework AVKit \
  -framework CryptoKit \
  -o "$BUILD_DIR/MediaWorkbench-x86_64" \
  "${SOURCES[@]}"; then
  lipo -create "$BUILD_DIR/MediaWorkbench-arm64" "$BUILD_DIR/MediaWorkbench-x86_64" -output "$BUILD_DIR/MediaWorkbench"
else
  cp "$BUILD_DIR/MediaWorkbench-arm64" "$BUILD_DIR/MediaWorkbench"
  echo "warning: Intel slice unavailable; keeping arm64 build" >&2
fi

cp "$BUILD_DIR/MediaWorkbench" "$STAGE_APP/Contents/MacOS/CutLoom"
cp "$ROOT/macos/Info.plist" "$STAGE_APP/Contents/Info.plist"
if [ -f "$ROOT/macos/Assets/AppIcon.icns" ]; then
  cp "$ROOT/macos/Assets/AppIcon.icns" "$STAGE_APP/Contents/Resources/AppIcon.icns"
fi
if [ -f "$ROOT/macos/Assets/AppIcon-Dark.icns" ]; then
  cp "$ROOT/macos/Assets/AppIcon-Dark.icns" "$STAGE_APP/Contents/Resources/AppIcon-Dark.icns"
fi
if [ -f "$ROOT/macos/Assets/AppIcon-1024.png" ]; then
  cp "$ROOT/macos/Assets/AppIcon-1024.png" "$STAGE_APP/Contents/Resources/BrandMark.png"
fi
if [ -f "$ROOT/macos/Assets/AppIcon-Dark-1024.png" ]; then
  cp "$ROOT/macos/Assets/AppIcon-Dark-1024.png" "$STAGE_APP/Contents/Resources/BrandMark-Dark.png"
fi
chmod +x "$STAGE_APP/Contents/MacOS/CutLoom"

if ! command -v codesign >/dev/null 2>&1; then
  echo "error: codesign is required to build the macOS app" >&2
  exit 1
fi
codesign --force --deep --sign - "$STAGE_APP" >/dev/null
codesign --verify --deep --strict "$STAGE_APP"
"$STAGE_APP/Contents/MacOS/CutLoom" --self-test
"$STAGE_APP/Contents/MacOS/CutLoom" --self-test-integrations

BACKUP_APP=""
if [ -e "$APP" ]; then
  BACKUP_APP="$OUT_DIR/.CutLoom.app.prev.$$"
  rm -rf "$BACKUP_APP"
  mv "$APP" "$BACKUP_APP"
fi
if mv "$STAGE_APP" "$APP"; then
  if [ -n "$BACKUP_APP" ]; then
    rm -rf "$BACKUP_APP"
  fi
else
  if [ -n "$BACKUP_APP" ] && [ -e "$BACKUP_APP" ]; then
    mv "$BACKUP_APP" "$APP" || true
  fi
  exit 1
fi

echo "$APP"
