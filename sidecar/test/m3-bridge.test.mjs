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

test('collectBrandTelemetry puts browser-read followers into effect at once, and keeps work metrics pending until approved', async (t) => {
  const cfg = loadConfig();
  if (!isExecutableFile(cfg.cutloomBin)) {
    t.skip('Build Inchwise or set CUTLOOM_BIN to run the native bridge integration');
    return;
  }

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m3-bridge-'));
  const isolatedRoot = path.join(tmp, 'root');
  const epDir = path.join(tmp, 'ep62_fixture');
  fs.mkdirSync(path.join(epDir, 'out'), { recursive: true });

  try {
    // 1. Seed isolated CutLoom workspace + 14 accounts + one VK episode
    execFileSync(cfg.cutloomBin, ['--create-item', '--title', '前置占位条目', '--root', isolatedRoot]);
    execFileSync(cfg.cutloomBin, ['--seed-extended-accounts', '--root', isolatedRoot]);

    fs.writeFileSync(
      path.join(epDir, '说明.md'),
      `# 62《桥接测试》\n## 发布文案\n**B站**\n- 标题：\`桥接测试B站标题\`\n- 简介：\`测试正文\`\n`
    );
    fs.writeFileSync(path.join(epDir, 'out', '成片.mp4'), Buffer.from('00000018ftypisom'));
    const importedRaw = execFileSync(cfg.cutloomBin, ['--import-vk-episode', epDir, '--root', isolatedRoot], { encoding: 'utf8' });
    const epId = JSON.parse(importedRaw).itemId;

    // 2. Register episode + published bilibili task inside Sidecar hub.db
    const bundleDir = path.join(tmp, 'bundle');
    fs.mkdirSync(bundleDir, { recursive: true });
    fs.writeFileSync(
      path.join(bundleDir, 'publish.json'),
      JSON.stringify({
        version: 1,
        id: epId,
        episode: 62,
        name: '桥接测试',
        brand: '墨点实验室',
        platforms: {
          bilibili: { title: '桥接测试B站标题', desc: '测试正文', accountId: 'acct_modian_bilibili' },
        },
        x_cutloom: { episodeId: epId, brand: '墨点实验室' },
      })
    );
    const db = openSidecarDB(path.join(tmp, 'hub.db'));
    db.upsertEpisode({ id: epId, episode: '62', name: '桥接测试', brand: '墨点实验室', dir: bundleDir, schedule: null });
    db.setTask(epId, 'bilibili', 'published', '已发布', { url: 'https://www.bilibili.com/video/BV1testM3' });

    const notifications = [];
    const mockDriver = {
      sleep: async () => {},
      async ensure() {},
      async withTab(url, fn) { return fn(777); },
      async evaluate(tabId, expr) {
        if (String(expr).includes('index/stat')) {
          return { total: 42000, inc: 100, tend: [{ date_key: Math.floor(Date.parse('2026-11-15T12:00:00Z') / 1000), total_inc: 50 }] };
        }
        if (String(expr).includes('arc_audits')) {
          return { view: 77777, like: 3200, reply: 140, favorite: 890, share: 210, coin: 400, danmaku: 120 };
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

    // Followers read from the platform's own back-end take effect at once (so 「今天」 follows); work metrics wait.
    assert.equal(result.followers.bilibili.total, 42000);
    const newest = (q) => q.reduce((a, b) => (a.date > b.date ? a : b));
    assert.equal(newest(result.followers.bilibili.queued).status, 'active');
    const dates = result.followers.bilibili.queued.map((d) => d.date);
    assert.deepEqual(dates, [...dates].sort(), 'written oldest first');
    assert.equal(result.metricProposals.length, 1);

    const propFile = result.metricProposals[0].filePath;
    assert.ok(fs.existsSync(propFile));
    const propJson = JSON.parse(fs.readFileSync(propFile, 'utf8'));
    assert.equal(propJson.schemaVersion, 'handoff.v2');
    assert.equal(propJson.action, 'ingest_video_data');
    assert.deepEqual(propJson.base.touchedFields, ['metrics', 'releases']);

    // BEFORE APPROVE: the followers already count; the 77777 views must not.
    const widgetBefore = fetchWidgetSummary(cfg, { rootOverride: isolatedRoot });
    assert.equal(widgetBefore.totalFollowers, 42000, 'Browser-read followers should be in effect');
    assert.ok(!JSON.stringify(widgetBefore).includes('77777'), 'Unapproved metrics leaked into widget-summary!');
    assert.ok(notifications.some((m) => m.includes('积微「今天」已同步') && m.includes('作品数据提案')));

    // Collecting again changes nothing: today's count is the same capture time or older, past days keep theirs.
    const again = await collectBrandTelemetry({
      config: cfg, db, brand: '墨点实验室', rootOverride: isolatedRoot, drvFactory: () => mockDriver,
      notify: async () => {}, only: ['bilibili'], now: new Date('2026-11-16T10:05:00Z'),
    });
    const today = newest(again.followers.bilibili.queued).date;
    assert.ok(again.followers.bilibili.queued.filter((d) => d.date !== today).every((d) => d.status === 'kept'));

    // AFTER --approve on the handoff.v2 proposal: widget-summary now includes approved episode views,
    // while pending account snapshot STILL waits for Account pending review!
    execFileSync(cfg.cutloomBin, ['--approve', propFile, '--root', isolatedRoot], { encoding: 'utf8' });
    const widgetAfter = fetchWidgetSummary(cfg, { rootOverride: isolatedRoot });
    assert.equal(widgetAfter.totalFollowers, 42000);
    assert.equal(widgetAfter.latestEpisode?.totalViews, 77777, 'Approved handoff metrics should appear in widget-summary');
    db.close();
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});
