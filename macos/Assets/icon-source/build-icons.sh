#!/bin/bash
set -euo pipefail

# Regenerates Light & Dark 1024px brand marks and macOS multi-resolution .icns bundles from draw-icon.swift.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ASSETS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/inchwise-icon-build.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

build_variant() {
  local mode="$1"      # light | dark
  local suffix=""
  if [ "$mode" = "dark" ]; then
    suffix="-Dark"
  fi

  local regular_png="$TMP_DIR/regular${suffix}.png"
  local bold_png="$TMP_DIR/bold${suffix}.png"
  local tiny_png="$TMP_DIR/tiny${suffix}.png"

  if [ "$mode" = "dark" ]; then
    swift "$SCRIPT_DIR/draw-icon.swift" "$regular_png" dark
    swift "$SCRIPT_DIR/draw-icon.swift" "$bold_png" dark bold
    swift "$SCRIPT_DIR/draw-icon.swift" "$tiny_png" dark tiny
  else
    swift "$SCRIPT_DIR/draw-icon.swift" "$regular_png"
    swift "$SCRIPT_DIR/draw-icon.swift" "$bold_png" bold
    swift "$SCRIPT_DIR/draw-icon.swift" "$tiny_png" tiny
  fi

  local iconset="$TMP_DIR/AppIcon${suffix}.iconset"
  mkdir -p "$iconset"

  sips -z 16 16     "$tiny_png"    --out "$iconset/icon_16x16.png"      >/dev/null
  sips -z 32 32     "$bold_png"    --out "$iconset/icon_16x16@2x.png"   >/dev/null
  sips -z 32 32     "$bold_png"    --out "$iconset/icon_32x32.png"      >/dev/null
  sips -z 64 64     "$regular_png" --out "$iconset/icon_32x32@2x.png"   >/dev/null
  sips -z 128 128   "$regular_png" --out "$iconset/icon_128x128.png"    >/dev/null
  sips -z 256 256   "$regular_png" --out "$iconset/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$regular_png" --out "$iconset/icon_256x256.png"    >/dev/null
  sips -z 512 512   "$regular_png" --out "$iconset/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "$regular_png" --out "$iconset/icon_512x512.png"    >/dev/null
  cp "$regular_png"                      "$iconset/icon_512x512@2x.png"

  cp "$regular_png" "$ASSETS_DIR/AppIcon${suffix}-1024.png"
  iconutil -c icns "$iconset" -o "$ASSETS_DIR/AppIcon${suffix}.icns"
  echo "built $ASSETS_DIR/AppIcon${suffix}.icns and AppIcon${suffix}-1024.png"
}

build_variant light
build_variant dark
