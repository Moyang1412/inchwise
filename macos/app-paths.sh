#!/bin/bash

app_bundle_executable() {
  local executable=Inchwise
  if [ "$(basename "$1")" = CutLoom.app ]; then
    executable=CutLoom
  fi
  printf '%s/Contents/MacOS/%s\n' "${1%/}" "$executable"
}

default_app_bundle() {
  local name dist candidate executable
  for name in Inchwise.app CutLoom.app; do
    for dist in dist-next dist; do
      candidate="$1/$dist/$name"
      executable=$(app_bundle_executable "$candidate")
      if [ -f "$executable" ] && [ -x "$executable" ]; then
        printf '%s\n' "$candidate"
        return
      fi
    done
  done
  printf '%s/dist-next/Inchwise.app\n' "$1"
}

check_app_bundle_identity() {
  local bundle="$1" executable plist
  executable=$(app_bundle_executable "$bundle")
  plist="$bundle/Contents/Info.plist"
  if [ ! -f "$executable" ] || [ ! -x "$executable" ]; then
    printf 'Missing executable: %s\n' "$executable"
    return 1
  fi
  if [ "$(/usr/bin/plutil -extract CFBundleExecutable raw "$plist")" != "${executable##*/}" ]; then
    printf '%s requires CFBundleExecutable=%s\n' "$plist" "${executable##*/}"
    return 1
  fi
  if [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$plist")" != local.cutloom.native ]; then
    printf '%s requires CFBundleIdentifier=local.cutloom.native\n' "$plist"
    return 1
  fi
}
