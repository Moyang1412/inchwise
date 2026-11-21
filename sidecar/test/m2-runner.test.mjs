import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';
import { ALL_PLATFORMS, loadConfig, resolveBrandProfile } from '../src/config.mjs';
import { openSidecarDB } from '../src/db.mjs';
import { createHub, validateBundleWithPlugin } from '../src/hub.mjs';

function makeTempBundle(root, id, brand, extraPlatforms = {}) {
  const dir = path.join(root, id);
  fs.mkdirSync(path.join(dir, '封面'), { recursive: true });
  fs.writeFileSync(path.join(dir, '成片.mp4'), Buffer.from('00000018ftypisom', 'utf8'));
  fs.writeFileSync(path.join(dir, '封面', 'cover-3x4.png'), Buffer.from('png'));
  fs.writeFileSync(path.join(dir, '封面', 'cover-4x3.png'), Buffer.from('png'));
  fs.writeFileSync(path.join(dir, '封面', 'cover-16x9.png'), Buffer.from('png'));

  const publish = {
    version: 1,
    id,
    episode: 62,
    name: `测试视频 ${id}`,
    brand,
    video: '成片.mp4',
    durationSec: 90,
    covers: {
      '3x4': '封面/cover-3x4.png',
      '4x3': '封面/cover-4x3.png',
      '16x9': '封面/cover-16x9.png',
    },
    schedule: '2026-11-25T18:00:00+08:00',
    platforms: {
      bilibili: { covers: ['4x3'], title: 'B站测试标题', desc: '测试简介', tags: ['科普'] },
      xhs: { covers: ['3x4'], title: '小红书短标题', body: '小红书测试正文', topics: ['科普'] },
      douyin: { covers: ['4x3'], title: '抖音标题', body: '抖音正文', topics: ['网络科学', '科普'] },
      channels: { covers: ['4x3'], shortTitle: '视频号十个字短标题', body: '视频号描述', topics: ['科普'] },
      youtube: { covers: ['16x9'], title: 'YouTube Test Title', desc: 'English description', tags: ['math'] },
      x: { covers: [], text: 'Testing X post without auto-submit' },
      instagram: { covers: ['16x9'], caption: 'Testing IG Reel draft without auto-submit' },
      ...extraPlatforms,
    },
    x_cutloom: {
      schemaVersion: 'cutloom-publish.v1',
      episodeId: id,
      issueCode: '62',
      brand,
      platformSchedules: {
        channels: '2026-11-25T18:00:00+08:00',
      },
    },
  };
  fs.writeFileSync(path.join(dir, 'publish.json'), JSON.stringify(publish, null, 2));
  return dir;
}

function makeMockDriverRecorder(profileCfg, hooks = {}) {
  const calls = { ensure: 0, evaluated: [], runBatches: [], linksCalled: null };
  return {
    calls,
    profileCfg,
    sleep: async () => {},
    async ensure() { calls.ensure += 1; },
    async checkLogin(ids) { return Object.fromEntries(ids.map((id) => [id, { ok: true }])); },
    async withTab(url, fn) { return fn(901); },
    async evaluate(tabId, expr) {
      calls.evaluated.push(expr);
      if (String(expr).includes('[data-mention]') && hooks.douyinTopics) {
        return hooks.douyinTopics;
      }
      if (String(expr).includes('ytcp-video-row') || String(expr).includes('scheduled_content') || String(expr).includes('tweetTextarea_0') || String(expr).includes('AppTabBar_Profile_Link')) {
        return null;
      }
      return '';
    },
    async runBatch(project, batch, onState) {
      calls.runBatches.push([...batch]);
      const out = [];
      for (const id of batch) {
        const st = { id, status: '待你发布', tabId: 100 + out.length, logs: [] };
        onState(st);
        out.push(st);
      }
      return out;
    },
    async screenshot(tabId) { return Buffer.from(`fake-jpeg-tab-${tabId}`); },
    async links(project, ids) {
      calls.linksCalled = ids;
      return hooks.links ? hooks.links(project, ids) : {};
    },
    async close() {},
  };
}

test('dual-brand profile routing isolates chromePort and userDataDir', () => {
  const cfg = loadConfig();
  const modian = resolveBrandProfile('墨点实验室', cfg);
  const moyang = resolveBrandProfile('莫扬', cfg);
  assert.equal(modian.chromePort, 9333);
  assert.equal(moyang.chromePort, 9334);
  assert.notEqual(modian.userDataDir, moyang.userDataDir);
  assert.match(modian.userDataDir, /modian$/);
  assert.match(moyang.userDataDir, /moyang$/);
});

test('hub.run stops ALL 7 platforms at awaiting_user with zero submit clicks and archives screenshots', async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m2-test-'));
  try {
    const db = openSidecarDB(path.join(tmp, 'hub.db'));
    const notes = [];
    const seenProfiles = [];
    const mockDrivers = [];

    const cfg = loadConfig();
    const hub = createHub({
      config: cfg,
      db,
      validateFn: async () => ({ ok: true }),
      notify: async (text, meta) => { notes.push({ text, brand: meta?.brand }); },
      createDriver: (profileCfg) => {
        seenProfiles.push(profileCfg);
        const drv = makeMockDriverRecorder(profileCfg, {
          douyinTopics: ['网络科学', '科普'],
        });
        mockDrivers.push(drv);
        return drv;
      },
    });

    const epDir = makeTempBundle(tmp, 'ep62_modian', '墨点实验室');
    const res = await hub.run({ bundleDir: epDir });
    assert.equal(seenProfiles[0].chromePort, 9333);
    assert.equal(res.tasks.length, 7);

    for (const p of ALL_PLATFORMS) {
      const task = res.tasks.find((t) => t.platform === p);
      assert.ok(task, `missing task for ${p}`);
      assert.equal(task.state, 'awaiting_user', `${p} MUST stop at awaiting_user, got ${task.state}`);
      assert.ok(fs.existsSync(path.join(epDir, '发布档案', `${p}.jpg`)), `screenshot proof missing for ${p}`);
    }

    // Assert zero auto-submit DOM selectors were ever evaluated
    const evals = mockDrivers[0].calls.evaluated.join('\n');
    assert.ok(!evals.includes('#done-button'), 'YouTube #done-button must never be touched');
    assert.ok(!evals.includes('tweetButton'), 'X tweetButton must never be touched');

    // Re-running without --force must respect LOCKED awaiting_user state and run 0 batches
    const rerun = await hub.run({ bundleDir: epDir });
    assert.equal(rerun.todo.length, 0);
    assert.equal(mockDrivers.length, 1, 'LOCKED tasks must skip driver launch');

    // Second brand (莫扬) must route to separate port 9334 & userDataDir
    const moyangDir = makeTempBundle(tmp, 'ep63_moyang', '莫扬');
    await hub.run({ bundleDir: moyangDir });
    assert.equal(seenProfiles[1].chromePort, 9334);
    assert.notEqual(seenProfiles[1].userDataDir, seenProfiles[0].userDataDir);
    assert.ok(notes.some((n) => n.brand === '墨点实验室'));
    // Cards carry the browser's own brand name (积微 calls it 「莫扬Moyang」), however the work names it.
    assert.ok(notes.some((n) => n.brand === resolveBrandProfile('莫扬', cfg).brand));

    // The same work filled for another brand has its own progress: 墨点's locked tasks must not skip 莫扬's, and
    // 墨点's record keeps its brand.
    const crossBrand = await hub.run({ bundleDir: epDir, brand: '莫扬' });
    assert.equal(crossBrand.episodeId, 'ep62_modian@moyang');
    assert.equal(crossBrand.tasks.length, 7);
    assert.ok(crossBrand.tasks.every((t) => t.state === 'awaiting_user'));
    assert.equal(db.getEpisode('ep62_modian').brand, '墨点实验室');
    assert.ok(db.getTasks('ep62_modian').every((t) => t.state === 'awaiting_user'));
    db.close();
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('hub.run honors skip platforms and hub.sync alerts on >60s schedule drift', async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m2-sync-'));
  try {
    const db = openSidecarDB(path.join(tmp, 'hub.db'));
    const notes = [];
    const cfg = loadConfig();
    const hub = createHub({
      config: cfg,
      db,
      validateFn: async () => ({ ok: true }),
      notify: async (text, meta) => { notes.push({ text, brand: meta?.brand }); },
      createDriver: (profileCfg) => makeMockDriverRecorder(profileCfg, {
        douyinTopics: ['网络科学'], // Only 1/2 topics recognized -> still awaiting_user with warning
        links: () => ({
          channels: { status: '已定时', time: '2026-11-25 15:00' }, // Drifted 3 hours from 18:00!
          bilibili: { status: '已发布', url: 'https://www.bilibili.com/video/BV1test' },
        }),
      }),
    });

    const epDir = makeTempBundle(tmp, 'ep62_skip_drift', '墨点实验室', {
      youtube: { skip: 'CutLoom 已记录发布链接' },
    });
    const runOut = await hub.run({ bundleDir: epDir });
    const ytTask = runOut.tasks.find((t) => t.platform === 'youtube');
    assert.equal(ytTask.state, 'skipped');
    const dyTask = runOut.tasks.find((t) => t.platform === 'douyin');
    assert.equal(dyTask.state, 'awaiting_user');
    assert.match(dyTask.detail, /1\/2/);

    const syncOut = await hub.sync({ episodeId: 'ep62_skip_drift' });
    assert.equal(syncOut.driftAlerts.length, 1);
    assert.equal(syncOut.driftAlerts[0].platform, 'channels');
    assert.ok(notes.some((n) => n.text.includes('偏差超过 60s') && n.brand === '墨点实验室'));
    db.close();
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('validateBundleWithPlugin supports external plugin validators and CutLoom bundle format', async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m2-plugin-'));
  try {
    const stubPlugin = path.join(tmp, 'stub-plugin');
    fs.mkdirSync(path.join(stubPlugin, 'tools'), { recursive: true });
    fs.writeFileSync(
      path.join(stubPlugin, 'tools', 'validate.mjs'),
      `import fs from 'node:fs'; import path from 'node:path';
       const d = JSON.parse(fs.readFileSync(path.join(process.argv[2], 'publish.json'), 'utf8'));
       if (d.version !== 1 || !d.platforms?.channels?.shortTitle) process.exit(1);`
    );
    const epDir = makeTempBundle(tmp, 'ep62_stub', '墨点实验室');
    const res = await validateBundleWithPlugin(epDir, stubPlugin);
    assert.equal(res.ok, true);

    const refBundleLib = '/tmp/ref-maitian-pub/lib/bundle.js';
    if (fs.existsSync(refBundleLib)) {
      const { validate } = await import(pathToFileURL(refBundleLib).href);
      const pj = JSON.parse(fs.readFileSync(path.join(epDir, 'publish.json'), 'utf8'));
      const files = new Set(['成片.mp4', '封面/cover-3x4.png', '封面/cover-4x3.png', '封面/cover-16x9.png']);
      const report = validate(pj, files);
      assert.deepEqual(report.errors, []);
    }
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});
