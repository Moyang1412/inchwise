#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/macos/app-paths.sh"
APP_BUNDLE="${INCHWISE_APP_BUNDLE:-${CUTLOOM_APP_BUNDLE:-$(default_app_bundle "$PROJECT_DIR")}}"
APP="$(app_bundle_executable "$APP_BUNDLE")"
NATIVE_ROOT="$(mktemp -d /tmp/inchwise-native-root.XXXXXX)"
ROOT="$(mktemp -d /tmp/media-workbench-native-test.XXXXXX)"
TEST_HOME="$(mktemp -d /tmp/inchwise-native-home.XXXXXX)"
export HOME="$TEST_HOME"
mkdir -p "$TEST_HOME/Library/Application Support"
HOME_SNAPSHOT_BEFORE="$(mktemp /tmp/inchwise-home-before.XXXXXX)"
HOME_SNAPSHOT_AFTER="$(mktemp /tmp/inchwise-home-after.XXXXXX)"
HOME_SNAPSHOT_AFTER_GUARDS="$(mktemp /tmp/inchwise-home-after-guards.XXXXXX)"
cleanup_roots() {
  rm -rf "${NATIVE_ROOT:-}" "${ROOT:-}" "${SEEDED_ROOT:-}" "${SEEDED_SHOTS:-}" "${SNAPSHOT_GUARD_DIR:-}" "${TEST_HOME:-}"
  rm -f "${HOME_SNAPSHOT_BEFORE:-}" "${HOME_SNAPSHOT_AFTER:-}" "${HOME_SNAPSHOT_AFTER_GUARDS:-}"
}
trap cleanup_roots EXIT

check_app_bundle_identity "$APP_BUNDLE" >&2
echo 'app-bundle-identity: PASS'

if [ ! -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]; then
  echo 'app-icon: FAIL'
  exit 1
fi

if otool -L "$APP" | grep -E 'DeepSeek|WebKit|127\\.0\\.0\\.1' >/dev/null; then
  echo 'independent-runtime: FAIL'
  exit 1
fi
echo 'independent-runtime: PASS'

"$APP" --self-test
"$APP" --self-test-integrations

find "$TEST_HOME/Library/Application Support" -print | sort > "$HOME_SNAPSHOT_BEFORE"

# Snapshot and UI verification must refuse both an omitted root and the real Application Support/Inchwise path.
SNAPSHOT_GUARD_DIR="$(mktemp -d /tmp/inchwise-snapshot-guard.XXXXXX)"
if INCHWISE_SNAPSHOT_SEED_WORKS=1 "$APP" --dump-snapshots "$SNAPSHOT_GUARD_DIR" >/dev/null 2>&1; then
  echo 'isolated-cli-guards: FAIL (dump-snapshots accepted an omitted --root)' >&2
  exit 1
fi
if "$APP" --verify-ui >/dev/null 2>&1; then
  echo 'isolated-cli-guards: FAIL (verify-ui accepted an omitted --root)' >&2
  exit 1
fi
if INCHWISE_SNAPSHOT_SEED_WORKS=1 "$APP" --dump-snapshots "$SNAPSHOT_GUARD_DIR" \
    --root "$TEST_HOME/Library/Application Support/Inchwise" >/dev/null 2>&1; then
  echo 'isolated-cli-guards: FAIL (dump-snapshots accepted the real user data root)' >&2
  exit 1
fi
if INCHWISE_SNAPSHOT_SEED_WORKS=1 "$APP" --dump-snapshots "$SNAPSHOT_GUARD_DIR" \
    --root "$TEST_HOME/Library/Application Support/inchwise" >/dev/null 2>&1; then
  echo 'isolated-cli-guards: FAIL (dump-snapshots accepted lowercase real user data root)' >&2
  exit 1
fi
find "$TEST_HOME/Library/Application Support" -print | sort > "$HOME_SNAPSHOT_AFTER_GUARDS"
if ! cmp -s "$HOME_SNAPSHOT_BEFORE" "$HOME_SNAPSHOT_AFTER_GUARDS"; then
  echo 'isolated-cli-guards: FAIL (rejected CLI changed Application Support)' >&2
  diff -u "$HOME_SNAPSHOT_BEFORE" "$HOME_SNAPSHOT_AFTER_GUARDS" >&2 || true
  exit 1
fi
echo 'isolated-cli-guards: PASS (missing and real roots rejected without writes)'

# A fresh workspace: the extended preset accounts, one day of followers through the account CLI, then the
# read-only exports the widget and the 浏览器助手 use.
"$APP" --seed-extended-accounts --root "$NATIVE_ROOT" >/dev/null
"$APP" account snapshot add --account acct_modian_bilibili --date 2026-11-20 --followers 1200 --source manual --root "$NATIVE_ROOT" >/dev/null
"$APP" account snapshot add --account acct_modian_bilibili --date 2026-11-20 --followers 1200 --source manual --dry-run --root "$NATIVE_ROOT" >/dev/null
STATE_BEFORE=$(shasum -a 256 "$NATIVE_ROOT/state.json" | cut -d' ' -f1)
ACCOUNTS_JSON=$("$APP" --export accounts --root "$NATIVE_ROOT")
WIDGET_JSON=$("$APP" --export widget-summary --root "$NATIVE_ROOT")
WORKS_JSON=$("$APP" --export account-works --root "$NATIVE_ROOT")
if [[ "$(shasum -a 256 "$NATIVE_ROOT/state.json" | cut -d' ' -f1)" != "$STATE_BEFORE" ]]; then
  echo 'native-state-and-exports: FAIL (a read-only export changed state.json)'
  exit 1
fi
python3 - "$NATIVE_ROOT/state.json" "$ACCOUNTS_JSON" "$WIDGET_JSON" "$WORKS_JSON" <<'PY'
import json, sys
state = json.load(open(sys.argv[1]))
accounts, widget, works = (json.loads(x) for x in sys.argv[2:5])
assert state['schemaVersion'] == 2 and state['coreMeta']['stateHash'].startswith('sha256:'), state.get('coreMeta')
ids = {a['id'] for a in accounts['accounts']} if isinstance(accounts, dict) else {a['id'] for a in accounts}
assert 'acct_modian_bilibili' in ids, ids
assert widget['activeOnly'] is True and widget['totalFollowers'] >= 1200, widget
assert works.get('ok') is True, works
print('native-state-and-exports: PASS (state.json unchanged by the exports)')
PY
# Removed or malformed commands fail with 2 at once, never open a window (perl's alarm stops a hang) and never
# fall back to the real workspace.
expect_exit_2() {
  local status=0
  perl -e 'alarm 20; exec @ARGV' "$APP" "$@" >/dev/null 2>&1 || status=$?
  if [[ "$status" != 2 ]]; then
    echo "removed-export-rejected: FAIL ($* exited $status)"
    exit 1
  fi
}
expect_exit_2 --export agent --root "$NATIVE_ROOT"
expect_exit_2 --export --root "$NATIVE_ROOT"
expect_exit_2 --create-item --title x --root "$NATIVE_ROOT"
expect_exit_2 --root --export accounts
echo 'removed-export-rejected: PASS (removed flags, unknown export, --root without a directory)'

CORRUPT="$(mktemp -d /tmp/media-workbench-native-corrupt.XXXXXX)"
cp "$NATIVE_ROOT/state.json" "$CORRUPT/state.json"
mkdir -p "$CORRUPT/backups"
cp "$NATIVE_ROOT/state.json" "$CORRUPT/backups/state-good.json"
printf '{broken' > "$CORRUPT/state.json"
"$APP" --seed-extended-accounts --root "$CORRUPT" >/dev/null
python3 - "$CORRUPT" <<'PY'
import json, sys
from pathlib import Path
root=Path(sys.argv[1])
assert any(root.glob('corrupt-*'))
assert json.loads((root / 'state.json').read_text())['accounts']
print('backup-recovery: PASS')
PY
rm -rf "${CORRUPT:?}"

# Verify atomic pending-commit crash recovery via separate process launch
PENDING_ROOT="$(mktemp -d /tmp/media-workbench-pending-commit.XXXXXX)"
"$APP" --seed-extended-accounts --root "$PENDING_ROOT" >/dev/null
python3 - "$PENDING_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
state = json.loads((root / 'state.json').read_text())
meta = state['coreMeta']
pending = {
    'afterHash': meta['stateHash'],
    'event': {'id': 'evt:cli-crash-test', 'revision': meta['revision'], 'action': 'crash_recovery_test'},
    'receipt': {'id': 'rcpt:cli-crash-test', 'kind': 'receipt', 'status': 'accepted', 'revision': meta['revision'], 'afterHash': meta['stateHash'], 'idempotencyKey': 'cli-crash-idem-1'}
}
(root / 'pending-commit.json').write_text(json.dumps(pending, ensure_ascii=False))
PY
"$APP" --seed-extended-accounts --root "$PENDING_ROOT" >/dev/null
"$APP" --seed-extended-accounts --root "$PENDING_ROOT" >/dev/null
python3 - "$PENDING_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
assert not (root / 'pending-commit.json').exists(), 'pending-commit.json should be cleaned after recovery'
events = [json.loads(line) for line in (root / 'events.ndjson').read_text().splitlines() if line.strip()]
assert sum(1 for e in events if e.get('id') == 'evt:cli-crash-test') == 1
print('pending-commit-recovery: PASS')
PY
rm -rf "${PENDING_ROOT:?}"

bash "$PROJECT_DIR/macos/lint.sh" --bundle "$APP_BUNDLE"

VERIFY_ROOT="$(mktemp -d /tmp/inchwise-verify.XXXXXX)"
cp -R "$NATIVE_ROOT/"* "$VERIFY_ROOT/"
UI_JSON=$("$APP" --verify-ui --root "$VERIFY_ROOT")
rm -rf "${VERIFY_ROOT:?}"
python3 - "$UI_JSON" <<'PY'
import json, sys
ui = json.loads(sys.argv[1])
assert ui.get('ok') is True and ui.get('issueCount') == 0 and ui.get('viewCount', 0) > 50, ui
print('native-verification-and-lint: PASS')
PY

# The same layout and visual-language checks on a workspace full of works (the snapshot demo data), where 复盘
# and 今天 show every label they have.
SEEDED_ROOT="$(mktemp -d /tmp/inchwise-verify-seeded.XXXXXX)"
SEEDED_SHOTS="$(mktemp -d /tmp/inchwise-verify-shots.XXXXXX)"
INCHWISE_SNAPSHOT_SEED_WORKS=1 "$APP" --dump-snapshots "$SEEDED_SHOTS" --root "$SEEDED_ROOT" >/dev/null 2>&1
SEEDED_JSON=$("$APP" --verify-ui --root "$SEEDED_ROOT")
rm -rf "${SEEDED_ROOT:?}" "${SEEDED_SHOTS:?}"
python3 - "$SEEDED_JSON" <<'PY'
import json, sys
ui = json.loads(sys.argv[1])
assert ui.get('ok') is True and ui.get('issueCount') == 0, ui.get('issues')
metrics = {m['mode']: m for m in ui['workspaceVisualMetrics']}
assert metrics['light:insights']['boldLabels'] >= 3, 'the seeded 复盘 should show a work'
print('native-verification-with-works: PASS')
PY
find "$TEST_HOME/Library/Application Support" -print | sort > "$HOME_SNAPSHOT_AFTER"
if ! cmp -s "$HOME_SNAPSHOT_BEFORE" "$HOME_SNAPSHOT_AFTER"; then
  echo 'native-migration-cli-boundary: FAIL (CLI entry points changed Application Support)' >&2
  diff -u "$HOME_SNAPSHOT_BEFORE" "$HOME_SNAPSHOT_AFTER" >&2 || true
  exit 1
fi
if find "$TEST_HOME/Library/Application Support" \( -type l -o -name '.inchwise-migration.lock' -o -name 'Inchwise-migration.json' -o -name 'budget' \) -print -quit | grep -q .; then
  echo 'native-migration-cli-boundary: FAIL (migration artifact found)' >&2
  exit 1
fi
echo 'native-migration-cli-boundary: PASS'
echo 'native-suite: PASS'
