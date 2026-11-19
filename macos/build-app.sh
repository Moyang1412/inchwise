#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/macos/app-paths.sh"
OUT_DIR="${CUTLOOM_DIST_DIR:-$ROOT/dist-next}"
APP="$OUT_DIR/Inchwise.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
mkdir -p "$OUT_DIR"
BUILD_DIR="$(mktemp -d "$OUT_DIR/.inchwise-build.XXXXXX")"
STAGE_APP="$BUILD_DIR/Inchwise.app"

cleanup_build() {
  rm -rf "$BUILD_DIR"
}
trap cleanup_build EXIT

mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources"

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
STAGE_EXECUTABLE="$(app_bundle_executable "$STAGE_APP")"
ARCH=arm64

swiftc \
  -sdk "$SDK" \
  -target arm64-apple-macosx13.0 \
  -parse-as-library \
  "$OPT_FLAG" \
  -framework AppKit \
  -framework AVFoundation \
  -framework AVKit \
  -framework CryptoKit \
  -o "$BUILD_DIR/Inchwise-arm64" \
  "${SOURCES[@]}"

if [ "$DEV_MODE" -eq 1 ]; then
  cp "$BUILD_DIR/Inchwise-arm64" "$STAGE_EXECUTABLE"
elif swiftc \
  -sdk "$SDK" \
  -target x86_64-apple-macosx13.0 \
  -parse-as-library \
  -O \
  -framework AppKit \
  -framework AVFoundation \
  -framework AVKit \
  -framework CryptoKit \
  -o "$BUILD_DIR/Inchwise-x86_64" \
  "${SOURCES[@]}"; then
  lipo -create "$BUILD_DIR/Inchwise-arm64" "$BUILD_DIR/Inchwise-x86_64" -output "$STAGE_EXECUTABLE"
  ARCH=universal
else
  cp "$BUILD_DIR/Inchwise-arm64" "$STAGE_EXECUTABLE"
  echo "warning: Intel slice unavailable; keeping arm64 build" >&2
fi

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
for LPROJ in "$ROOT"/macos/Assets/*.lproj; do
  [ -d "$LPROJ" ] && cp -R "$LPROJ" "$STAGE_APP/Contents/Resources/"
done
chmod +x "$STAGE_EXECUTABLE"
check_app_bundle_identity "$STAGE_APP" >&2

if ! command -v codesign >/dev/null 2>&1; then
  echo "error: codesign is required to build the macOS app" >&2
  exit 1
fi
codesign --force --deep --sign - "$STAGE_APP" >/dev/null
codesign --verify --deep --strict "$STAGE_APP"
"$STAGE_EXECUTABLE" --self-test
"$STAGE_EXECUTABLE" --self-test-integrations

ARCHIVE=""
if [ "$DEV_MODE" -eq 0 ]; then
  ARCHIVE="Inchwise-macOS-$ARCH.zip"
  ditto -c -k --sequesterRsrc --keepParent "$STAGE_APP" "$BUILD_DIR/$ARCHIVE"
fi

BACKUP_APP=""
if [ -e "$APP" ]; then
  BACKUP_APP="$OUT_DIR/.Inchwise.app.prev.$$"
  mv "$APP" "$BACKUP_APP"
fi
restore_backup() {
  if [ -n "$BACKUP_APP" ]; then
    mv "$BACKUP_APP" "$APP"
  fi
}
if ! mv "$STAGE_APP" "$APP"; then
  restore_backup
  exit 1
fi
if [ -n "$ARCHIVE" ] && ! mv -f "$BUILD_DIR/$ARCHIVE" "$OUT_DIR/$ARCHIVE"; then
  rm -rf "$APP"
  restore_backup
  exit 1
fi
if [ -n "$BACKUP_APP" ]; then
  rm -rf "$BACKUP_APP"
fi

echo "$APP"
if [ -n "$ARCHIVE" ]; then
  echo "$OUT_DIR/$ARCHIVE"
fi
