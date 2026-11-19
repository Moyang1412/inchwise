#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/macos/app-paths.sh"
APP_BUNDLE="${CUTLOOM_APP_BUNDLE:-$(default_app_bundle "$PROJECT_DIR")}"
APP="$(app_bundle_executable "$APP_BUNDLE")"
NATIVE_ROOT="$(mktemp -d /tmp/cutloom-native-root.XXXXXX)"
ROOT="$(mktemp -d /tmp/media-workbench-native-test.XXXXXX)"
cleanup_roots() {
  rm -rf "${NATIVE_ROOT:-}" "${ROOT:-}"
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

swiftc -parse-as-library "$PROJECT_DIR/macos/Core/CanonicalJSON.swift" "$PROJECT_DIR/test/quality/CanonicalFloatProbe.swift" -o "$ROOT/canonical-float-probe"
FLOAT_LINES="$("$ROOT/canonical-float-probe")" node --input-type=module <<'JS'
import { stableStringify } from './core/handoff.js'
const expected = stableStringify([0.1, 0.2 + 0.1, 1e21, 1e-7, -0, 1.0, Number('9007199254740993'),
  1e-6, 1e20, 1000000000000000100, Number.MIN_VALUE, Number.MAX_VALUE])
const lines = process.env.FLOAT_LINES.split('\n')
if (lines.length !== 2 || lines.some(line => line !== expected)) throw new Error(`native/JS float mismatch: ${lines.join('\n')} vs ${expected}`)
console.log('native-js-canonical-floats: PASS')
JS

"$APP" --self-test
"$APP" --self-test-integrations
"$APP" --create-item --title "隔离测试初始条目" --body "前5秒抛出结论冲突" --root "$NATIVE_ROOT" >/dev/null
"$APP" --export agent --root "$NATIVE_ROOT" >/dev/null

CUTLOOM_STATE_PATH="$NATIVE_ROOT/state.json" node --input-type=module <<'JS'
import { readFile } from 'node:fs/promises'
import { stateHash } from './core/handoff.js'
const path = process.env.CUTLOOM_STATE_PATH
const state = JSON.parse(await readFile(path, 'utf8'))
if (state.coreMeta.stateHash !== stateHash(state)) throw new Error('native/JS hash mismatch')
if (state.schemaVersion !== 2 || state.episodes.length !== state.items.length) throw new Error('envelope migration mismatch')
console.log('native-state: PASS')
JS

if [ -f "$NATIVE_ROOT/state.json" ]; then
  cp "$NATIVE_ROOT/state.json" "$ROOT/state.json"
else
  "$APP" --create-item --root "$ROOT" >/dev/null
fi
if ! python3 - "$ROOT/state.json" <<'PY'
import json, sys
state=json.load(open(sys.argv[1]))
raise SystemExit(0 if any(x.get('kind') != 'content-work' for x in state.get('items', [])) else 1)
PY
then
  "$APP" --create-item --root "$ROOT" >/dev/null
fi
mkdir -p "$ROOT/content-fixture/out"
printf 'research fixture\n' > "$ROOT/content-fixture/研究.md"
printf '0:00.0  fixture\n' > "$ROOT/content-fixture/out/字幕.srt"
"$APP" --import-content-dir "$ROOT/content-fixture" --root "$ROOT" >/dev/null
CONTENT_ID="$(python3 - "$ROOT/state.json" <<'PY'
import hashlib, json, sys
from pathlib import Path
state=json.load(open(sys.argv[1]))
rows=state.get('contentRecords', [])
assert len(rows)==1
record=rows[0]
assert record['assetCount']==2 and record['workflowState']=='imported'
assert {x['relativePath'] for x in record['mappings']} == {'研究.md', 'out/字幕.srt'}
assert all('/private' not in x['relativePath'] for x in record['mappings'])
expected={
  '研究.md': (Path(record['sourceDirectory'])/'研究.md').read_bytes(),
  'out/字幕.srt': (Path(record['sourceDirectory'])/'out/字幕.srt').read_bytes(),
}
for mapping in record['mappings']:
    raw=expected[mapping['relativePath']]
    assert mapping['decision']=='accepted' and mapping['role'] in ('research','subtitle')
    assert mapping['bytes']==len(raw)
    assert mapping['sha256']==hashlib.sha256(raw).hexdigest()
assert record['sourceHash']==hashlib.sha256('\n'.join(sorted(hashlib.sha256(raw).hexdigest() for raw in expected.values())).encode()).hexdigest()
assets=[x for x in state['assets'] if x.get('contentId')==record['id']]
assert all(x.get('storageMode')=='linked' for x in assets)
assert {x['relativePath'] for x in assets} == set(expected)
print(record['id'])
PY
)"
"$APP" --request-changes "$CONTENT_ID" --root "$ROOT" >/dev/null
python3 - "$ROOT/state.json" "$CONTENT_ID" <<'PY'
import json, sys
state=json.load(open(sys.argv[1])); content_id=sys.argv[2]
record=next(x for x in state['contentRecords'] if x['id']==content_id)
assert record['checkpoints']['review']=='changes_requested'
assert state['reviews'][-1]['state']=='changes_requested'
print('content-review-history: PASS')
PY
if "$APP" --stage-release "$CONTENT_ID" "小红书" --root "$ROOT" >/dev/null 2>&1; then
  echo 'content-stage-gate: FAIL'
  exit 1
fi
"$APP" --complete-review "$CONTENT_ID" --root "$ROOT" >/dev/null
"$APP" --stage-release "$CONTENT_ID" "小红书" --root "$ROOT" >/dev/null
REV_BEFORE_DUP="$(python3 - "$ROOT/state.json" <<'PY'
import json, sys
print(json.load(open(sys.argv[1]))['coreMeta']['revision'])
PY
)"
"$APP" --stage-release "$CONTENT_ID" "小红书" --root "$ROOT" >/dev/null
python3 - "$ROOT" "$CONTENT_ID" "$REV_BEFORE_DUP" <<'PY'
import json, sys
from pathlib import Path
root=Path(sys.argv[1]); content_id=sys.argv[2]; rev_before=int(sys.argv[3])
state=json.loads((root/'state.json').read_text())
assert state['coreMeta']['revision']==rev_before
record=next(x for x in state['contentRecords'] if x['id']==content_id)
assert record['checkpoints']['qa']=='passed' and record['checkpoints']['review']=='passed'
release=next(x for x in state['releases'] if x['episodeId']==content_id)
assert release['status']=='staged'
packages=list((root/'exports/releases').glob('*.json'))
assert len(packages)==1
payload=json.loads(packages[0].read_text())
assert payload['remoteWrite'] is False and payload['inputs'] and payload['packageHash']
receipts=[json.loads(x) for x in (root/'handoff/receipts.ndjson').read_text().splitlines()]
content_receipts=[x for x in receipts if x.get('contentId')==content_id and x.get('kind')=='publication-receipt']
assert any(x.get('status')=='accepted' and x.get('idempotencyKey') for x in content_receipts)
assert any(x.get('status')=='duplicate' for x in content_receipts)
assert not list((root/'assets').glob('*'))
print('content-import-review-stage: PASS')
PY
REV_BEFORE_CHANGE="$(python3 - "$ROOT/state.json" <<'PY'
import json, sys
print(json.load(open(sys.argv[1]))['coreMeta']['revision'])
PY
)"
HASH_BEFORE_CHANGE="$(python3 - "$ROOT/state.json" <<'PY'
import json, sys
print(json.load(open(sys.argv[1]))['coreMeta']['stateHash'])
PY
)"
printf 'changed after review\n' > "$ROOT/content-fixture/研究.md"
if "$APP" --stage-release "$CONTENT_ID" "小红书" --root "$ROOT" >/dev/null 2>&1; then
  echo 'content-changed-input-gate: FAIL'
  exit 1
fi
python3 - "$ROOT/state.json" "$REV_BEFORE_CHANGE" "$HASH_BEFORE_CHANGE" <<'PY'
import json, sys
state=json.load(open(sys.argv[1]))
assert str(state['coreMeta']['revision'])==sys.argv[2]
assert state['coreMeta']['stateHash']==sys.argv[3]
PY
echo 'content-changed-input-gate: PASS'
QUARANTINE_ROOT="$(mktemp -d /tmp/media-workbench-quarantine.XXXXXX)"
cp "$ROOT/state.json" "$QUARANTINE_ROOT/state.json"
mkdir -p "$QUARANTINE_ROOT/content-fixture"
printf 'research fixture\n' > "$QUARANTINE_ROOT/content-fixture/研究.md"
printf 'unclassified\n' > "$QUARANTINE_ROOT/content-fixture/unknown.bin"
"$APP" --import-content-dir "$QUARANTINE_ROOT/content-fixture" --quarantine-other --root "$QUARANTINE_ROOT" >/dev/null
QUARANTINE_ID="$(python3 - "$QUARANTINE_ROOT/state.json" <<'PY'
import json, sys
state=json.load(open(sys.argv[1]))
record=next(x for x in reversed(state['contentRecords']) if x['sourceDirectory'].endswith('content-fixture'))
assert record['unresolvedCount']==1
assert any(x['decision']=='quarantined' for x in record['mappings'])
print(record['id'])
PY
)"
if "$APP" --stage-release "$QUARANTINE_ID" "小红书" --root "$QUARANTINE_ROOT" >/dev/null 2>&1; then
  echo 'content-quarantine-gate: FAIL'
  exit 1
fi
echo 'content-quarantine-gate: PASS'
rm -rf "${QUARANTINE_ROOT:?}"

ITEM_ID="$(python3 - "$ROOT/state.json" <<'PY'
import json, sys
print(next(x['id'] for x in json.load(open(sys.argv[1]))['items'] if x.get('kind') != 'content-work'))
PY
)"

"$APP" --schedule "$ITEM_ID" "小红书" "2026-12-01T10:00:00+08:00" --root "$ROOT" >/dev/null
"$APP" --record-metric "$ITEM_ID" "小红书" 0 null 3 null 0 --root "$ROOT" >/dev/null
python3 - "$ROOT/state.json" "$ITEM_ID" <<'PY'
import json, sys
state=json.load(open(sys.argv[1]))
item=next(x for x in state['items'] if x['id']==sys.argv[2])
assert item['scheduledAt']=='2026-12-01T10:00:00+08:00'
assert any(x['episodeId']==sys.argv[2] and x['status']=='planned' for x in state['releases'])
metric=state['metricSnapshots'][-1]['values']
assert metric['views']==0 and metric['likes'] is None and metric['comments']==3 and metric['shares'] is None and metric['saves']==0
print('schedule-metric: PASS')
PY
"$APP" --schedule "$ITEM_ID" "" none --root "$ROOT" >/dev/null
"$APP" --stage-release "$ITEM_ID" "小红书" --root "$ROOT" >/dev/null
python3 - "$ROOT" "$ITEM_ID" <<'PY'
import json, sys
from pathlib import Path
root=Path(sys.argv[1]); item_id=sys.argv[2]; state=json.loads((root/'state.json').read_text()); item=next(x for x in state['items'] if x['id']==item_id); meta=state['coreMeta']
release=next(x for x in state['releases'] if x['id']==f'release:{item_id}:小红书')
assert release['status']=='ready'
packages=list((root/'exports/releases').glob('*.json'))
assert packages and json.loads(packages[-1].read_text())['remoteWrite'] is False
print('platform-stage: PASS')

proposal={
 'schemaVersion':'handoff.v1','kind':'proposal','action':'save_draft','id':'proposal:test','actor':{'kind':'agent','id':'native-test'},
 'createdAt':'2026-11-11T13:00:00Z','correlationId':'test:proposal','idempotencyKey':'test:proposal:1',
 'base':{'stateId':meta['stateId'],'objectId':item['id'],'revision':meta['revision'],'hash':meta['stateHash']},
 'ops':[{'op':'save_draft','id':item['id'],'format':'script','text':'native test draft','by':'ai','engine':'test'}],
 'requiresApproval':True
}
(root/'proposal.json').write_text(json.dumps(proposal,ensure_ascii=False))
PY
"$APP" --validate "$ROOT/proposal.json" --root "$ROOT" >/dev/null
"$APP" --approve "$ROOT/proposal.json" --root "$ROOT" >/dev/null
"$APP" --approve "$ROOT/proposal.json" --root "$ROOT" >/dev/null
python3 - "$ROOT/state.json" "$ITEM_ID" <<'PY'
import json, sys
from pathlib import Path
state=json.load(open(sys.argv[1]))
item_id=sys.argv[2]
assert state['coreMeta']['revision'] >= 2
assert next(x for x in state['items'] if x['id']==item_id)['drafts']['script']['text']=='native test draft'
receipts=[json.loads(x) for x in Path(sys.argv[1]).parent.joinpath('handoff/receipts.ndjson').read_text().splitlines()]
assert any(x.get('status')=='accepted' for x in receipts)
assert any(x.get('status')=='duplicate' for x in receipts)
assert any(x.get('kind')=='publication-receipt' for x in receipts)
print('proposal-replay: PASS')
PY

CORRUPT="$(mktemp -d /tmp/media-workbench-native-corrupt.XXXXXX)"
cp "$NATIVE_ROOT/state.json" "$CORRUPT/state.json"
mkdir -p "$CORRUPT/backups"
cp "$NATIVE_ROOT/state.json" "$CORRUPT/backups/state-good.json"
printf '{broken' > "$CORRUPT/state.json"
"$APP" --export agent --root "$CORRUPT" >/dev/null
python3 - "$CORRUPT" <<'PY'
import sys
from pathlib import Path
root=Path(sys.argv[1])
assert any(root.glob('corrupt-*'))
print('backup-recovery: PASS')
PY
rm -rf "${CORRUPT:?}"

# Verify atomic pending-commit crash recovery via separate process launch
PENDING_ROOT="$(mktemp -d /tmp/media-workbench-pending-commit.XXXXXX)"
"$APP" --create-item --root "$PENDING_ROOT" >/dev/null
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
"$APP" --export agent --root "$PENDING_ROOT" >/dev/null
"$APP" --export agent --root "$PENDING_ROOT" >/dev/null
python3 - "$PENDING_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
assert not (root / 'pending-commit.json').exists(), 'pending-commit.json should be cleaned after recovery'
events = [json.loads(line) for line in (root / 'events.ndjson').read_text().splitlines() if line.strip()]
receipts = [json.loads(line) for line in (root / 'handoff/receipts.ndjson').read_text().splitlines() if line.strip()]
assert sum(1 for e in events if e.get('id') == 'evt:cli-crash-test') == 1
assert sum(1 for r in receipts if r.get('id') == 'rcpt:cli-crash-test') == 1
print('pending-commit-recovery: PASS')
PY
rm -rf "${PENDING_ROOT:?}"

# Verify handoff.v2 parallel disjoint-field proposals merge and overlapping-field conflicts block via CLI
V2_ROOT="$(mktemp -d /tmp/media-workbench-v2.XXXXXX)"
"$APP" --create-item --root "$V2_ROOT" >/dev/null
python3 - "$V2_ROOT" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
state = json.loads((root / 'state.json').read_text())
meta = state['coreMeta']
item = state['items'][0]
base = {
    'stateId': meta['stateId'],
    'objectId': item['id'],
    'revision': meta['revision'],
    'hash': meta['stateHash'],
    'objectRevision': item.get('objectRevision', 0),
}
p1 = {
    'schemaVersion': 'handoff.v2', 'kind': 'proposal', 'action': 'propose_packaging', 'id': 'prop:v2:pkg',
    'actor': {'kind': 'agent', 'id': 'pkg-agent'}, 'createdAt': '2026-11-13T10:00:00Z',
    'correlationId': 'corr:v2:1', 'idempotencyKey': 'idem:v2:pkg',
    'base': {**base, 'touchedFields': ['packagingOptions']},
    'ops': [{'op': 'propose_packaging', 'label': 'CLI-A', 'title': '包装标题A', 'coverText': '封面大字', 'hookText': '5s钩子', 'platformRatio': '3:4'}],
}
p2 = {
    'schemaVersion': 'handoff.v2', 'kind': 'proposal', 'action': 'propose_storyboard', 'id': 'prop:v2:sb',
    'actor': {'kind': 'agent', 'id': 'sb-agent'}, 'createdAt': '2026-11-13T10:00:00Z',
    'correlationId': 'corr:v2:2', 'idempotencyKey': 'idem:v2:sb',
    'base': {**base, 'touchedFields': ['storyboardShots']},
    'ops': [{'op': 'propose_storyboard', 'shots': [{'shotType': '特写钩子', 'visual': '结果展示', 'voice': '直入主题', 'seconds': 5}]}],
}
p3 = {
    'schemaVersion': 'handoff.v2', 'kind': 'proposal', 'action': 'propose_packaging', 'id': 'prop:v2:conflict',
    'actor': {'kind': 'agent', 'id': 'conflict-agent'}, 'createdAt': '2026-11-13T10:00:00Z',
    'correlationId': 'corr:v2:3', 'idempotencyKey': 'idem:v2:conflict',
    'base': {**base, 'touchedFields': ['packagingOptions']},
    'ops': [{'op': 'propose_packaging', 'label': 'CLI-Conflict', 'title': '冲突包装', 'coverText': 'X', 'hookText': 'Y', 'platformRatio': '9:16'}],
}
(root / 'p1.json').write_text(json.dumps(p1, ensure_ascii=False))
(root / 'p2.json').write_text(json.dumps(p2, ensure_ascii=False))
(root / 'p3.json').write_text(json.dumps(p3, ensure_ascii=False))
PY
"$APP" --validate "$V2_ROOT/p1.json" --root "$V2_ROOT" >/dev/null
"$APP" --approve "$V2_ROOT/p1.json" --root "$V2_ROOT" >/dev/null
"$APP" --validate "$V2_ROOT/p2.json" --root "$V2_ROOT" >/dev/null
"$APP" --approve "$V2_ROOT/p2.json" --root "$V2_ROOT" >/dev/null
if "$APP" --approve "$V2_ROOT/p3.json" --root "$V2_ROOT" >/dev/null 2>&1; then
  echo 'handoff-v2-field-conflict: FAIL'
  exit 1
fi
python3 - "$V2_ROOT/state.json" <<'PY'
import json, sys
state = json.load(open(sys.argv[1]))
item = state['items'][0]
assert len(item.get('packagingOptions', [])) == 1
assert len(item.get('storyboardShots', [])) == 1
print('handoff-v2-field-concurrency: PASS')
PY
rm -rf "${V2_ROOT:?}"

# Verify post-publish video data ingestion interfaces (release binding, Chinese CSV, video-data-bundle.v1 JSON, dedup, template export, handoff.v2 ingest_video_data)
INGEST_ROOT="$(mktemp -d /tmp/media-workbench-ingest.XXXXXX)"
"$APP" --create-item --title "期号skia99测试视频" --body $'期号：skia99\nTikTok 实测留存分析' --root "$INGEST_ROOT" >/dev/null
ITEM_ID=$(python3 -c "import json,sys; d=json.load(open('$INGEST_ROOT/state.json')); print(d['items'][0]['id'])")
python3 - "$INGEST_ROOT/sample-cover.png" <<'PY'
import sys, zlib, struct
def png_bytes(w, h):
    row = b'\x00' + (b'\x33\x66\xcc\xff' * w)
    raw = row * h
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
open(sys.argv[1], 'wb').write(png_bytes(16, 20))
PY
"$APP" --set-cover "$ITEM_ID" "$INGEST_ROOT/sample-cover.png" --root "$INGEST_ROOT" >/dev/null
"$APP" --bind-release "$ITEM_ID" "TikTok" "https://www.tiktok.com/@creator/video/7705687533249678606" --root "$INGEST_ROOT" >/dev/null
"$APP" --export ingest-template --id "$ITEM_ID" --root "$INGEST_ROOT" > "$INGEST_ROOT/template.json"
python3 - "$INGEST_ROOT" "$ITEM_ID" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
item_id = sys.argv[2]
tmpl = json.loads((root / 'template.json').read_text())
assert tmpl.get('schemaVersion') == 'video-data-bundle.v1'
assert tmpl['records'][0]['match']['episodeId'] == item_id
assert tmpl['records'][0]['match']['issueCode'] == 'skia99'

csv_text = '\ufeff' + '期号,发布平台,播放量,点赞,评论,分享,收藏,点击率,5秒完播率,完播率,平均播放时长\n'
csv_text += 'skia99,TikTok,"12,345",678,42,19,150,6.8%,64.5%,31.0%,29.4\n'
(root / 'tiktok-zh.csv').write_text(csv_text, encoding='utf-8')

bundle = {
    'schemaVersion': 'video-data-bundle.v1',
    'source': 'cli-e2e-scraper',
    'records': [{
        'match': {'url': 'https://www.tiktok.com/@creator/video/7705687533249678606/', 'platform': 'TikTok'},
        'metrics': [{
            'observedAt': '2026-11-13T16:00:00Z',
            'values': {'views': 15900, 'likes': 910, 'comments': 55, 'ctr': 7.1, 'completionRate': 33.4},
            'retentionCurve': [{'second': 0, 'ratio': 100}, {'second': 5, 'ratio': 66.0}, {'second': 30, 'ratio': 41.0}],
            'trafficSources': {'recommended': 0.71, 'search': 0.21},
            'retentionNotes': '30秒前无明显掉线'
        }],
        'comments': [{'text': '这个第5秒的数据对比太清晰了，求源码！', 'author': '@viewer1', 'likes': 19}],
    }]
}
(root / 'bundle.json').write_text(json.dumps(bundle, ensure_ascii=False))
PY

REPORT1=$("$APP" --import-video-data "$INGEST_ROOT/tiktok-zh.csv" --json --root "$INGEST_ROOT")
REPORT2=$("$APP" --import-video-data "$INGEST_ROOT/tiktok-zh.csv" --json --root "$INGEST_ROOT")
REPORT_JSON=$("$APP" --import-video-data "$INGEST_ROOT/bundle.json" --json --root "$INGEST_ROOT")
python3 - "$INGEST_ROOT/state.json" "$REPORT1" "$REPORT2" "$REPORT_JSON" <<'PY'
import json, sys
state = json.load(open(sys.argv[1]))
r1, r2, rj = json.loads(sys.argv[2]), json.loads(sys.argv[3]), json.loads(sys.argv[4])
assert r1['matchedCount'] == 1 and r1['snapshotsAdded'] == 1, r1
assert r2['snapshotsAdded'] == 0 and r2['snapshotsDeduplicated'] == 1, r2
assert rj['matchedCount'] == 1 and rj['snapshotsAdded'] == 1 and rj['commentsAdded'] == 1, rj
assert any(s.get('retentionCurve') and s.get('trafficSources') for s in state.get('metricSnapshots', []))
assert any(r.get('platformPostId') == '7705687533249678606' for r in state.get('releases', []))
meta = state['coreMeta']
prop = {
    'schemaVersion': 'handoff.v2', 'kind': 'proposal', 'action': 'ingest_video_data', 'id': 'prop:v2:ingest',
    'actor': {'kind': 'agent', 'id': 'analytics-agent'}, 'createdAt': '2026-11-13T16:10:00Z',
    'correlationId': 'corr:v2:ingest', 'idempotencyKey': 'idem:v2:ingest',
    'base': {'stateId': meta['stateId'], 'objectId': 'batch', 'revision': meta['revision'], 'hash': meta['stateHash']},
    'ops': [{'op': 'ingest_video_data', 'match': {'issueCode': 'skia99', 'platform': 'TikTok'}, 'metrics': [{'observedAt': '2026-11-13T19:00:00Z', 'values': {'views': 19500, 'likes': 1120}}]}],
}
open(sys.argv[1].replace('state.json', 'ingest-prop.json'), 'w').write(json.dumps(prop, ensure_ascii=False))
PY
"$APP" --validate "$INGEST_ROOT/ingest-prop.json" --root "$INGEST_ROOT" >/dev/null
"$APP" --approve "$INGEST_ROOT/ingest-prop.json" --root "$INGEST_ROOT" >/dev/null
python3 - "$INGEST_ROOT/state.json" <<'PY'
import json, sys
state = json.load(open(sys.argv[1]))
assert any(s.get('values', {}).get('views') == 19500 and s.get('sourceKind') == 'agent-proposal' for s in state.get('metricSnapshots', []))
print('video-data-ingest-interfaces: PASS')
PY
rm -rf "${INGEST_ROOT:?}"

bash "$PROJECT_DIR/macos/lint.sh" --bundle "$APP_BUNDLE"

VERIFY_ROOT="$(mktemp -d /tmp/cutloom-verify.XXXXXX)"
if [ -f "$NATIVE_ROOT/state.json" ]; then
  cp -R "$NATIVE_ROOT/"* "$VERIFY_ROOT/"
else
  "$APP" --create-item --title "自检测试条目" --body "前5秒反常冲突钩子测试" --root "$VERIFY_ROOT" >/dev/null
fi
LIST_JSON=$("$APP" --list --compact --json --root "$VERIFY_ROOT")
LINT_OUT=$("$APP" --lint-item --root "$VERIFY_ROOT" || true)
UI_JSON=$("$APP" --verify-ui --root "$VERIFY_ROOT")
rm -rf "${VERIFY_ROOT:?}"
python3 - "$LIST_JSON" "$LINT_OUT" "$UI_JSON" <<'PY'
import json, sys
lst = json.loads(sys.argv[1])
lnt = json.loads(sys.argv[2])
ui = json.loads(sys.argv[3])
assert 'items' in lst and isinstance(lst['items'], list), lst
assert 'ok' in lnt and 'errors' in lnt, lnt
assert ui.get('ok') is True and ui.get('issueCount') == 0 and ui.get('viewCount', 0) > 50, ui
print('native-verification-and-lint: PASS')
PY
echo 'native-suite: PASS'
