#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $(uname -s) == Darwin ]] || { echo 'Requires macOS, Xcode command-line tools and a WindowServer session.' >&2; exit 1; }
command -v node >/dev/null
scratch=$(mktemp -d /tmp/cutloom-quality.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
mkdir -p test/quality/out "$scratch/home"
export HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home"
unset MEDIA_WORKBENCH_LLM_ENDPOINT MEDIA_WORKBENCH_LLM_API_KEY MEDIA_WORKBENCH_LLM_MODEL
xcrun swiftc -O -whole-module-optimization -parse-as-library -module-cache-path "$scratch/module-cache" \
  -o "$scratch/quality" macos/Core/*.swift macos/Services/*.swift macos/UI/*.swift \
  macos/App/MainSplitViewController.swift test/quality/QualityProbe.swift
node test/quality/run-baseline.mjs "$scratch" "${CUTLOOM_BASELINE_OUTPUT:-$PWD/test/quality/out/baseline.json}"
