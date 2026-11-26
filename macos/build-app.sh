#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/macos/app-paths.sh"
OUT_DIR="${INCHWISE_DIST_DIR:-${CUTLOOM_DIST_DIR:-$ROOT/dist-next}}"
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
  -framework ServiceManagement \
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
  -framework ServiceManagement \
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
# Native Light/Dark Dock & Finder icon without launch/quit color flashing:
# 1) When Xcode's actool is installed (local Xcode or GitHub Actions macOS CI), compile a multi-appearance
#    Assets.car + CFBundleIconName so macOS automatically switches Light/Dark even while the app is quit.
# 2) On CommandLineTools-only Macs without actool, match the static bundle AppIcon.icns to the host appearance
#    (override via INCHWISE_STATIC_ICON=light|dark|auto) so the Dock icon never flashes white<->black on launch/quit.
if xcrun --find actool >/dev/null 2>&1 && [ -f "$ROOT/macos/Assets/AppIcon-1024.png" ] && [ -f "$ROOT/macos/Assets/AppIcon-Dark-1024.png" ]; then
  XCASSETS="$BUILD_DIR/AppIcon.xcassets"
  APPICONSET="$XCASSETS/AppIcon.appiconset"
  mkdir -p "$APPICONSET"
  printf '{"info":{"author":"xcode","version":1}}\n' > "$XCASSETS/Contents.json"
  cp "$ROOT/macos/Assets/AppIcon-1024.png" "$APPICONSET/icon_light_1024.png"
  cp "$ROOT/macos/Assets/AppIcon-Dark-1024.png" "$APPICONSET/icon_dark_1024.png"
  cat > "$APPICONSET/Contents.json" <<'JSON'
{
  "images": [
    { "filename": "icon_light_1024.png", "idiom": "mac", "scale": "2x", "size": "512x512" },
    { "appearances": [{ "appearance": "luminosity", "value": "dark" }], "filename": "icon_dark_1024.png", "idiom": "mac", "scale": "2x", "size": "512x512" }
  ],
  "info": { "author": "xcode", "version": 1 }
}
JSON
  if xcrun actool --compile "$STAGE_APP/Contents/Resources" --platform macosx --minimum-deployment-target 13.0 \
      --app-icon AppIcon --output-partial-info-plist "$BUILD_DIR/icon-info.plist" "$XCASSETS" >/dev/null 2>&1; then
    plutil -replace CFBundleIconName -string AppIcon "$STAGE_APP/Contents/Info.plist"
  fi
else
  STATIC_ICON="${INCHWISE_STATIC_ICON:-auto}"
  if [ "$STATIC_ICON" = "auto" ]; then
    if [ "$(defaults read -g AppleInterfaceStyle 2>/dev/null || true)" = "Dark" ]; then
      STATIC_ICON="dark"
    else
      STATIC_ICON="light"
    fi
  fi
  if [ "$STATIC_ICON" = "dark" ] && [ -f "$ROOT/macos/Assets/AppIcon-Dark.icns" ]; then
    cp "$ROOT/macos/Assets/AppIcon-Dark.icns" "$STAGE_APP/Contents/Resources/AppIcon.icns"
  fi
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
# macOS remembers a Keychain 「始终允许」 for the app's signature. Ad hoc, that is the exact build, so every new build
# asks again; a local code-signing certificate named 「Inchwise Local Signing」 (made once in 钥匙串访问) keeps the
# same identity across builds. Without one (or with INCHWISE_SIGN_IDENTITY=-) the build is signed ad hoc as before.
# INCHWISE_SIGN_IDENTITY (before 3.0: CUTLOOM_SIGN_IDENTITY, still read) names another identity (signing fails rather than quietly going ad hoc), or "-" for ad hoc.
SIGN_IDENTITY="${INCHWISE_SIGN_IDENTITY:-${CUTLOOM_SIGN_IDENTITY:-}}"
if [ -z "$SIGN_IDENTITY" ]; then
  # The certificate's fingerprint, so two certificates with the same name can't make codesign refuse.
  SIGN_LINE="$( { security find-identity -p codesigning 2>/dev/null || true; } | awk '/"Inchwise Local Signing"/ && !/CSSMERR_TP_CERT_(EXPIRED|REVOKED)/ { print; exit }')"
  SIGN_IDENTITY="$(printf '%s\n' "$SIGN_LINE" | awk '{ print $2 }')"
  if printf '%s\n' "$SIGN_LINE" | grep -q 'CSSMERR_TP_NOT_TRUSTED'; then
    echo "note: Inchwise Local Signing is not trusted yet (CSSMERR_TP_NOT_TRUSTED); use Settings -> 转为免密保存 or trust it for Code Signing in Keychain Access" >&2
  fi
  SIGN_REQUIRED=0
else
  SIGN_REQUIRED=1
fi
if [ -n "$SIGN_IDENTITY" ] && [ "$SIGN_IDENTITY" != "-" ]; then
  if ! SIGN_ERROR="$(codesign --force --deep --sign "$SIGN_IDENTITY" "$STAGE_APP" 2>&1 >/dev/null)"; then
    if [ "$SIGN_REQUIRED" -eq 1 ]; then
      echo "error: could not sign with \"$SIGN_IDENTITY\": $SIGN_ERROR" >&2
      exit 1
    fi
    echo "warning: could not sign with Inchwise Local Signing ($SIGN_ERROR); signing ad hoc, so the Keychain will ask again for this build" >&2
    codesign --force --deep --sign - "$STAGE_APP" >/dev/null
  fi
else
  codesign --force --deep --sign - "$STAGE_APP" >/dev/null
fi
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
