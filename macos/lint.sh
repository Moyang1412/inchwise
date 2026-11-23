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

# 3. Prevent stale brand leaks in user-facing UI titles (NativeVerification checks the sidebar for them, so it may name them).
STALE_UI_MATCHES=$(grep -rnE '"(Media Workbench|MDeck|关于 MDeck|退出 MDeck|自媒体工作台|CutLoom|织帧|视频全流程创作台)"|视频全流程创作台' "${ALL_SWIFT[@]}" "$MACOS_DIR/Info.plist" | grep -v 'NativeVerification.swift' || true)
if [ -n "$STALE_UI_MATCHES" ]; then
  echo "LINT FAIL [brand-consistency]: Found legacy brand string in UI:" >&2
  echo "$STALE_UI_MATCHES" >&2
  FAIL=1
fi

# 3b. The app is Inchwise since 3.0. The old names CutLoom and MediaWorkbench stay only where they are written to
# disk or read by another process, so changing them would lose data or break a reader. Anything else is new code
# using an old name. Frozen names: bundle id / Keychain service / background task (local.cutloom.native…),
# UserDefaults keys ("CutLoom.…"), window and status-item autosave names, the data folders (MediaWorkbench,
# CutLoomBudget, CutLoomSidecar), the state protocol (media-workbench/core), widget and report values, and the
# pre-3.0 config keys, variables and app bundle that are still read as fallbacks.
FROZEN_SWIFT='local\.cutloom\.native|"CutLoom\.[A-Za-z]|"CutLoom(MainWindow|WeeklyReport|ReviewPatterns|Budget|Sidecar)"|app\.cutloom\.followers|appendingPathComponent\("MediaWorkbench"|media-workbench/core|Project/media-workbench/sidecar|cutloom-(widget|accounts)\.v1|ambiguous_cutloom_account|"cutloom(Bin|Root)"|CUTLOOM_[A-Z_]+|CutLoom\.app|"织帧'
FROZEN_SIDECAR='Inchwise\\|CutLoom|CutLoomSidecar|MediaWorkbench|CutLoom\.app|x-cutloom-readonly|cutloom-widget|(ambiguous|no_matching)_cutloom_account|cutloom(Bin|Root)|CUTLOOM_[A-Z_]+|cutloom-sidecar-|!== .CutLoom.'
# Comment lines may say what a name used to be.
LEGACY_NAMES=$( { grep -nE '[Cc]ut[Ll]oom|MediaWorkbench|media-workbench' "${ALL_SWIFT[@]}" | grep -vE "$FROZEN_SWIFT" || true; } ; \
  { grep -nE '[Cc]ut[Ll]oom|MediaWorkbench|media-workbench' "$ROOT"/sidecar/src/*.mjs "$ROOT"/sidecar/widget/*.js | grep -vE "$FROZEN_SIDECAR" || true; } )
LEGACY_NAMES=$(printf '%s\n' "$LEGACY_NAMES" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(//|/\*|\*)' | grep -vE 'DataLocations\.swift|DataDirectoryMigrator\.swift|InchwiseSelfTests\+Migration\.swift' | grep -v '^$' || true)
if [ -n "$LEGACY_NAMES" ]; then
  echo "LINT FAIL [legacy-name]: Found CutLoom / MediaWorkbench outside the frozen identifiers. Use Inchwise, or add the name to the frozen list in macos/lint.sh with the reason it must not change:" >&2
  echo "$LEGACY_NAMES" >&2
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
  source "$MACOS_DIR/app-paths.sh"
  BUNDLE_PATH="${2:-${INCHWISE_APP_BUNDLE:-${CUTLOOM_APP_BUNDLE:-$(default_app_bundle "$ROOT")}}}"
  if [ ! -f "$BUNDLE_PATH/Contents/Resources/AppIcon.icns" ] || [ ! -f "$BUNDLE_PATH/Contents/Resources/AppIcon-Dark.icns" ]; then
    echo "LINT FAIL [bundle-icon]: $BUNDLE_PATH missing light/dark AppIcon .icns in Contents/Resources" >&2
    FAIL=1
  fi
  if ! IDENTITY_ERROR="$(check_app_bundle_identity "$BUNDLE_PATH")"; then
    echo "LINT FAIL [bundle-identity]: $IDENTITY_ERROR" >&2
    FAIL=1
  fi
fi

# 7. Report Chinese copy spacing without failing lint.
if ! python3 - "$ROOT" <<'PY'
from bisect import bisect_right
from functools import lru_cache
from pathlib import Path
import re
import sys

HAN = r"[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\U00020000-\U000323af]"
CODE_TOKEN = re.compile(r'//[^\n]*|/\*|#*(?:"""|")|[()]')
COMMENT_TOKEN = re.compile(r"/\*|\*/")
MIXED = re.compile(rf"{HAN}(?=[A-Za-z\d])|[A-Za-z\d](?={HAN})")
NUMBER_FORMAT = re.compile(r"%%|%(?:\d+\$)?[-+#0 ']*\d*(?:\.\d+)?(?:hh|ll|[hljztL])?[diuoxXfFeEgGaA]")
NUMBER = r"\d+(?:[.,]\d+)*"
UNIT = r"(?:毫秒|微秒|纳秒|秒|分钟|小时|千米|公里|厘米|毫米|米|千克|公斤|毫克|克|吨|毫升|升|摄氏度|度|年|月|日|周|天|万|亿|元)"
TIGHT_TOKEN = re.compile(rf"(?<![A-Za-z\d])(?:B站|(?:{NUMBER}{UNIT})+)")
DATE_FORMAT = re.compile(r"(?:yyyy年 *)?M{1,2}月 *(?:d{1,2}日 *)?(?:E{1,4}|HH:mm)?")
DOT_SPACING = re.compile(r"(?<! )·|·(?! )| (?= ·)|· (?= )")
OTHER_SEPARATOR = re.compile(r"(?<=[\w）)])[^\S\n]*([/／|])[^\S\n]*(?=[\w（(⌃⌘↑↓])")
# Slashes can carry meaning as units, ratios, or parts of a URL or path.
SLASH_SYNTAX = re.compile(
    r"字/分|\b\d+(?:/\d+)+\b|\b[a-z][\w+.-]*://[^\s）)。，]+|"
    r"(?:~/|\.\.?/)[\w./-]+|[a-z][\w.-]*(?:/[\w.-]+)+\.[A-Za-z0-9]+|"
    r"[a-z][\w.-]*(?:/[A-Za-z0-9_.-]+){2,}(?:/[\w.-]+)*|"
    r"[a-z][\w.-]*(?:/[\w.-]+)+/(?=\W|$)"
)


@lru_cache(maxsize=None)
def string_tokens(opener):
    hashes = "#" * (len(opener) - len(opener.lstrip("#")))
    closing = opener.lstrip("#") + hashes
    escape = re.escape("\\" + hashes)
    return re.compile(re.escape(closing) + rf"|{escape}(u\{{[0-9a-fA-F]{{1,8}}\}}|[\s\S])")


class SwiftLiterals:
    def __init__(self, source):
        self.source = source
        self.literals = []
        self.scan_code(0)

    def scan_code(self, start, parentheses=0):
        """Walk Swift code, entering a string or skipping a comment as needed."""
        while match := CODE_TOKEN.search(self.source, start):
            token = match[0]
            start = match.end()
            if token.startswith("//"):
                continue
            if token == "/*":
                depth = 1
                for comment in COMMENT_TOKEN.finditer(self.source, start):
                    depth += 1 if comment[0] == "/*" else -1
                    if depth == 0:
                        start = comment.end()
                        break
                else:
                    return len(self.source)
            elif token.endswith('"'):
                start = self.scan_string(token, start)
            elif parentheses:
                if token == "(":
                    parentheses += 1
                elif token == ")":
                    parentheses -= 1
                    if parentheses == 0:
                        return start
        return len(self.source)

    def scan_string(self, opener, start):
        tokens = string_tokens(opener)
        # Track source offsets so a warning in a multiline literal names its own line.
        parts, offsets = [], []
        cursor = start
        while match := tokens.search(self.source, cursor):
            parts.append(self.source[cursor:match.start()])
            offsets.extend(range(cursor, match.start()))
            escaped = match[1]
            if escaped is None:
                self.literals.append((start, match.start(), "".join(parts), offsets))
                return match.end()
            cursor = match.end()
            if escaped == "(":
                cursor = self.scan_code(cursor, parentheses=1)
                rendered = "1"
            elif escaped.startswith("u{"):
                scalar = int(escaped[2:-1], 16)
                rendered = chr(scalar) if scalar <= 0x10ffff else "\ufffd"
            else:
                rendered = {"0": "\0", "n": "\n", "r": "\n", "t": "\t", "\n": ""}.get(escaped, escaped)
            parts.append(rendered)
            offsets.extend([match.start()] * len(rendered))
        return len(self.source)


def warning_positions(copy):
    if not re.search(HAN, copy) or DATE_FORMAT.fullmatch(copy):
        return []
    tight = {
        index for token in TIGHT_TOKEN.finditer(copy)
        for index in range(token.start(), token.end() - 1)
    }
    slash_syntax = {
        index for token in SLASH_SYNTAX.finditer(copy)
        for index in range(token.start(), token.end())
    }
    return [
        *(m.start() for m in MIXED.finditer(copy) if m.start() not in tight),
        *(m.start() for m in DOT_SPACING.finditer(copy)),
        *(m.start() for m in re.finditer("｜", copy)),
        *(m.start(1) for m in OTHER_SEPARATOR.finditer(copy) if m.start(1) not in slash_syntax),
    ]


def warnings_in(path):
    source = path.read_text(encoding="utf-8")
    line_starts = [0, *(match.end() for match in re.finditer("\n", source)), len(source)]
    warnings = set()
    for start, end, copy, offsets in SwiftLiterals(source).literals:
        # Preserve offsets while interpreting printf number conversions as digits.
        copy = NUMBER_FORMAT.sub(lambda m: ("%" if m[0] == "%%" else "1") * len(m[0]), copy)
        for position in warning_positions(copy):
            line = bisect_right(line_starts, offsets[position])
            fragment = source[max(start, line_starts[line - 1]):min(end, line_starts[line])]
            warnings.add((line, fragment.strip()))
    return sorted(warnings)


root = Path(sys.argv[1])
macos = root / "macos"
paths = sorted([*(macos / "UI").rglob("*.swift"), *(macos / "App").glob("*.swift")])
warnings = [
    f"{path.relative_to(root)}:{line}: {fragment}"
    for path in paths for line, fragment in warnings_in(path)
]
if warnings:
    print(f"LINT WARN [ui-copy-spacing]: {len(warnings)} Chinese copy fragments")
    print("\n".join(warnings))
PY
then
  echo "LINT WARN [ui-copy-spacing]: Scan could not complete." >&2
fi

if [ "$FAIL" -ne 0 ]; then
  exit 1
fi

echo "[lint] PASS"
