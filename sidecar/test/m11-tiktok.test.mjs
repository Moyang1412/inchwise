import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { ALL_PLATFORMS, LOGIN_PAGES, SIDECAR_ROOT, SLUG_TO_CN, loadConfig } from '../src/config.mjs';
import { openSidecarDB } from '../src/db.mjs';
import { ChromeDriver } from '../src/driver.mjs';
import { followerCollectors, scrapeFollowersForProfile } from '../src/followers.mjs';
import { createHub } from '../src/hub.mjs';
import { accountPlatforms, matchAccountId, platformSlug } from '../src/inchwise-bridge.mjs';

test('TikTok config constants, batches, and bridge slug mapping', () => {
  assert.equal(SLUG_TO_CN.tiktok, 'TikTok');
  assert.ok(ALL_PLATFORMS.includes('tiktok'));
  assert.equal(LOGIN_PAGES.tiktok, 'https://www.tiktok.com/tiktokstudio');
  const exampleCfg = loadConfig(path.join(SIDECAR_ROOT, 'config.example.json'));
  assert.ok(exampleCfg.batches.flat().includes('tiktok'));
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'inchwise-m11-cfg-'));
  try {
    const emptyCfgPath = path.join(tmpDir, 'config.json');
    fs.writeFileSync(emptyCfgPath, '{}');
    const defaultCfg = loadConfig(emptyCfgPath);
    assert.ok(defaultCfg.batches.flat().includes('tiktok'));
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }

  assert.equal(platformSlug('TikTok'), 'tiktok');
  assert.equal(platformSlug('tiktok'), 'tiktok');

  const accounts = [
    { id: 'tk_1', brand: '测试品牌', platform: 'TikTok', enabled: true },
    { id: 'b_1', brand: '测试品牌', platform: 'B站', enabled: true },
  ];
  assert.deepEqual(accountPlatforms(accounts, '测试品牌'), ['bilibili', 'tiktok']);
  assert.equal(matchAccountId(accounts, '测试品牌', 'TikTok'), 'tk_1');
});

test('ChromeDriver.checkLogin partitions ADAPTERS, runs native checkTikTokLogin, and skips unknown platforms safely', async () => {
  const createdUrls = [];
  const closedTabs = [];
  const preflightArgs = [];

  const loggedInDriver = new ChromeDriver(
    { pluginDir: '/unused' },
    { brand: '测试品牌', key: 'test', chromePort: 9399, userDataDir: '/tmp/unused' },
    {
      sleep: async () => {},
      shim: {
        async launchChrome() {},
        closeConnection() {},
        chrome: {
          tabs: {
            async create({ url }) {
              createdUrls.push(url);
              return { id: 77, url };
            },
            async get(id) {
              return { id, url: 'https://www.tiktok.com/tiktokstudio' };
            },
            async remove(id) {
              closedTabs.push(id);
            },
          },
        },
      },
      pluginLibs: {
        pub: {
          ADAPTERS: { bilibili: { url: 'https://member.bilibili.com' } },
          async preflight(ids) {
            preflightArgs.push(ids);
            return Object.fromEntries(ids.map((id) => [id, { ok: true }]));
          },
        },
        cdp: {
          async evaluate() {
            return {
              href: 'https://www.tiktok.com/tiktokstudio',
              text: 'TikTok Studio Upload Analytics Followers 12.5K',
              hasStudio: true,
            };
          },
        },
      },
    },
  );

  const res = await loggedInDriver.checkLogin(['bilibili', 'tiktok', 'threads']);
  assert.deepEqual(preflightArgs, [['bilibili']]);
  assert.equal(res.bilibili.ok, true);
  assert.equal(res.tiktok.ok, true);
  assert.equal(res.threads.ok, false);
  assert.equal(res.threads.skipped, true);
  assert.ok(createdUrls.includes(LOGIN_PAGES.tiktok));
  assert.deepEqual(closedTabs, [77]);

  // Logged-out TikTok redirect reports ok: false with clear reason instead of crashing.
  const loggedOutDriver = new ChromeDriver(
    { pluginDir: '/unused' },
    { brand: '测试品牌', key: 'test', chromePort: 9399, userDataDir: '/tmp/unused' },
    {
      sleep: async () => {},
      shim: {
        async launchChrome() {},
        closeConnection() {},
        chrome: {
          tabs: {
            async create({ url }) { return { id: 88, url }; },
            async get(id) { return { id, url: 'https://www.tiktok.com/login' }; },
            async remove() {},
          },
        },
      },
      pluginLibs: {
        pub: { ADAPTERS: {}, async preflight() { throw new Error('must not run'); } },
        cdp: { async evaluate() { return { href: 'https://www.tiktok.com/login', text: 'Log in to TikTok' }; } },
      },
    },
  );
  const outRes = await loggedOutDriver.checkLogin(['tiktok']);
  assert.equal(outRes.tiktok.ok, false);
  assert.match(outRes.tiktok.reason, /没有登录/);
});

test('hub.doctor excludes skipped platforms from bad alerts while reporting TikTok login state', async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'inchwise-m11-'));
  const db = openSidecarDB(path.join(tmp, 'hub.db'));
  const notes = [];
  try {
    const accounts = [
      { id: 'b1', brand: '墨点实验室', platform: 'B站', enabled: true },
      { id: 't1', brand: '墨点实验室', platform: 'TikTok', enabled: true },
    ];
    const hub = createHub({
      config: loadConfig(path.join(SIDECAR_ROOT, 'config.example.json')),
      db,
      notify: async (msg) => notes.push(msg),
      fetchAccounts: () => accounts,
      createDriver: () => ({
        async ensure() {},
        async checkLogin(ids) {
          assert.deepEqual(ids, ['bilibili', 'tiktok']);
          return {
            bilibili: { ok: true },
            tiktok: { ok: true },
          };
        },
        async openForLogin() {},
        async close() {},
      }),
    });
    const doc = await hub.doctor({ brand: '墨点实验室' });
    assert.equal(doc.ok, true);
    assert.deepEqual(doc.bad, []);
    assert.equal(notes.length, 0);
    assert.ok(doc.lines.some((l) => l.includes('TikTok：✅ 已登录')));
  } finally {
    db.close();
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('followerCollectors.tiktok parses Studio DOM, body text, rehydration JSON fallback, and login gate', async () => {
  // 1. Studio DOM selector count
  const domDrv = {
    sleep: async () => {},
    async withTab(url, fn) {
      assert.equal(url, 'https://www.tiktok.com/tiktokstudio');
      return fn(1);
    },
    async evaluate() {
      return { loggedOut: false, domCount: '12.5K', bodyText: 'Followers', profileHref: '/@inchwise' };
    },
  };
  const domRes = await followerCollectors.tiktok(domDrv);
  assert.equal(domRes.total, 12500);
  assert.deepEqual(domRes.history, []);

  // 2. Profile rehydration JSON fallback when Studio count is absent
  let evalStep = 0;
  const fallbackDrv = {
    sleep: async () => {},
    async withTab(_url, fn) { return fn(2); },
    async evaluate(_tab, expr) {
      evalStep += 1;
      if (evalStep === 1) {
        return { loggedOut: false, domCount: '', bodyText: 'Followers', profileHref: '/@inchwise_tk' };
      }
      if (expr.includes('location.href')) return 1;
      return { exact: 48210 };
    },
  };
  const scraped = await scrapeFollowersForProfile(fallbackDrv, {}, { only: ['tiktok'] });
  assert.equal(scraped.tiktok.total, 48210);
  assert.equal(scraped.tiktok.series[0].total, 48210);

  // 3. Logged-out redirect returns null
  const loggedOutDrv = {
    sleep: async () => {},
    async withTab(_url, fn) { return fn(3); },
    async evaluate() { return { loggedOut: true }; },
  };
  assert.equal(await followerCollectors.tiktok(loggedOutDrv), null);
});
