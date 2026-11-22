import { execFileSync } from 'node:child_process';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { isExecutableFile, loadConfig, resolveCutLoomBin } from '../src/config.mjs';
import { openSidecarDB } from '../src/db.mjs';
import { collectBrandTelemetry } from '../src/collectors.mjs';
import { fetchWidgetSummary, matchAccountId, runCutLoomCLI } from '../src/cutloom-bridge.mjs';
import { resolveFollowerSeries } from '../src/followers.mjs';
import { parseMetricNumber } from '../src/metrics.mjs';

test('parseMetricNumber and resolveFollowerSeries handle localized numbers and backfill', () => {
  assert.equal(parseMetricNumber('1.2万'), 12000);
  assert.equal(parseMetricNumber('6,017'), 6017);
  assert.equal(parseMetricNumber('5.3K'), 5300);

  const series = resolveFollowerSeries(
    {
      total: 1000,
      todayNet: 20,
      history: [
        { day: '2026-11-15', net: 30 },
        { day: '2026-11-14', net: 50 },
      ],
    },
    '2026-11-16'
  );
  assert.deepEqual(series, [
    { day: '2026-11-16', total: 1000 },
    { day: '2026-11-15', total: 980 },
    { day: '2026-11-14', total: 950 },
  ]);
});

test('matchAccountId only answers when one enabled account fits the brand and platform', () => {
  const one = { id: 'a1', enabled: true, brand: '墨点实验室', platform: 'B站' };
  const two = { id: 'a2', enabled: true, brand: '墨点实验室', platform: 'B站' };
  const off = { id: 'a3', enabled: false, brand: '墨点实验室', platform: 'B站' };
  assert.equal(matchAccountId([one, off], '墨点实验室', 'bilibili'), 'a1');
  assert.equal(matchAccountId([one, two], '墨点实验室', 'bilibili'), null);
  assert.equal(matchAccountId([one], '莫扬', 'bilibili'), null);
});

test('the native bridge prefers Inchwise and falls back to the executable legacy bundle', (t) => {
  const projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'inchwise-bin-test-'));
  t.after(() => fs.rmSync(projectDir, { recursive: true, force: true }));
  const current = path.join(projectDir, 'dist-next', 'Inchwise.app', 'Contents', 'MacOS', 'Inchwise');
  const legacy = path.join(projectDir, 'dist-next', 'CutLoom.app', 'Contents', 'MacOS', 'CutLoom');
  const writeBin = (file, label, mode) => {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, `#!/bin/sh\ncat <<'OUTPUT'\n${label}\nOUTPUT\n`, { mode });
  };

  assert.equal(resolveCutLoomBin('', projectDir), current);
  writeBin(legacy, 'legacy', 0o755);
  const fallback = resolveCutLoomBin('', projectDir);
  assert.equal(fallback, legacy);
  assert.equal(runCutLoomCLI({ cutloomBin: fallback }, []).trim(), 'legacy');

  writeBin(current, 'current', 0o644);
  assert.equal(resolveCutLoomBin('', projectDir), legacy);
  fs.chmodSync(current, 0o755);
  assert.equal(resolveCutLoomBin('', projectDir), current);
  assert.equal(resolveCutLoomBin(legacy, projectDir), current);
  assert.equal(runCutLoomCLI({ cutloomBin: current }, []).trim(), 'current');
  assert.equal(runCutLoomCLI({ cutloomBin: legacy }, []).trim(), 'legacy');
  const customBin = path.join(projectDir, 'custom-entry');
  assert.equal(resolveCutLoomBin(customBin, projectDir), customBin);
  assert.throws(() => runCutLoomCLI({ cutloomBin: customBin }, []), /找不到积微可执行文件/);
});

test('collectBrandTelemetry puts browser-read followers into effect at once', async (t) => {
  const cfg = loadConfig();
  if (!isExecutableFile(cfg.cutloomBin)) {
    t.skip('Build Inchwise or set CUTLOOM_BIN to run the native bridge integration');
    return;
  }

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m3-bridge-'));
  const isolatedRoot = path.join(tmp, 'root');

  try {
    // An isolated Inchwise workspace with the extended preset accounts.
    execFileSync(cfg.cutloomBin, ['--seed-extended-accounts', '--root', isolatedRoot]);
    const db = openSidecarDB(path.join(tmp, 'hub.db'));

    const notifications = [];
    const mockDriver = {
      sleep: async () => {},
      async ensure() {},
      async withTab(url, fn) { return fn(777); },
      async evaluate(tabId, expr) {
        if (String(expr).includes('index/stat')) {
          return { total: 42000, inc: 100, tend: [{ date_key: Math.floor(Date.parse('2026-11-15T12:00:00Z') / 1000), total_inc: 50 }] };
        }
        return null;
      },
      async close() {},
    };

    const result = await collectBrandTelemetry({
      config: cfg,
      db,
      brand: '墨点实验室',
      rootOverride: isolatedRoot,
      drvFactory: () => mockDriver,
      notify: async (msg) => { notifications.push(msg); },
      only: ['bilibili'],
      now: new Date('2026-11-16T10:00:00Z'),
    });

    // Followers read from the platform's own back-end take effect at once (so 「今天」 follows).
    assert.equal(result.followers.bilibili.total, 42000);
    assert.equal(result.metricProposals, undefined, 'collecting no longer files work-metric proposals');
    const newest = (q) => q.reduce((a, b) => (a.date > b.date ? a : b));
    assert.equal(newest(result.followers.bilibili.queued).status, 'active');
    const dates = result.followers.bilibili.queued.map((d) => d.date);
    assert.deepEqual(dates, [...dates].sort(), 'written oldest first');

    const widget = fetchWidgetSummary(cfg, { rootOverride: isolatedRoot });
    assert.equal(widget.totalFollowers, 42000, 'Browser-read followers should be in effect');
    assert.ok(notifications.some((m) => m.includes('积微「今天」已同步')));

    // Collecting again changes nothing: today's count is the same capture time or older, past days keep theirs.
    const again = await collectBrandTelemetry({
      config: cfg, db, brand: '墨点实验室', rootOverride: isolatedRoot, drvFactory: () => mockDriver,
      notify: async () => {}, only: ['bilibili'], now: new Date('2026-11-16T10:05:00Z'),
    });
    const today = newest(again.followers.bilibili.queued).date;
    assert.ok(again.followers.bilibili.queued.filter((d) => d.date !== today).every((d) => d.status === 'kept'));
    db.close();
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});
