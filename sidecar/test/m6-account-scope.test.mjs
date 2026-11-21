import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { loadConfig } from '../src/config.mjs';
import { collectBrandTelemetry } from '../src/collectors.mjs';
import { accountPlatforms, matchAccountId, platformSlug } from '../src/cutloom-bridge.mjs';
import { openSidecarDB } from '../src/db.mjs';
import { createHub } from '../src/hub.mjs';

const acc = (id, brand, platform, enabled = true) => ({ id, brand, platform, enabled });
const accounts = [
  acc('m_b', '墨点实验室', 'B站'), acc('m_y', '墨点实验室', 'YouTube'), acc('m_d', '墨点实验室', '抖音'), acc('m_x', '墨点实验室', '小红书'),
  acc('y_b', '莫扬Moyang', 'bilibili'), acc('y_y', '莫扬Moyang', 'YouTube'), acc('y_off', '莫扬Moyang', '抖音', false),
  acc('y_gzh', '莫扬Moyang', '公众号'),
];

test('platform names match the way the app spells them, and a brand covers only what it added', () => {
  assert.equal(platformSlug('B站'), 'bilibili');
  assert.equal(platformSlug('Bilibili'), 'bilibili');
  assert.equal(platformSlug('xiaohongshu'), 'xhs');
  assert.equal(platformSlug('Twitter'), 'x');
  assert.equal(platformSlug('公众号'), null);
  assert.equal(matchAccountId(accounts, '莫扬Moyang', 'bilibili'), 'y_b');
  assert.deepEqual(accountPlatforms(accounts, '墨点实验室'), ['bilibili', 'xhs', 'douyin', 'youtube']);
  // A switched-off 抖音 and a 公众号 (no browser page) add nothing.
  assert.deepEqual(accountPlatforms(accounts, '莫扬Moyang'), ['bilibili', 'youtube']);
  assert.deepEqual(accountPlatforms(accounts, '没有的品牌'), []);
});

function hubWith(fetchAccounts) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m6-'));
  const opened = [];
  const checked = [];
  const db = openSidecarDB(path.join(tmp, 'hub.db'));
  const hub = createHub({
    config: loadConfig(),
    db,
    notify: async () => {},
    fetchAccounts,
    createDriver: () => ({
      async ensure() {},
      async openForLogin(urls) { opened.push(...urls); },
      async checkLogin(ids) { checked.push(...ids); return Object.fromEntries(ids.map((id) => [id, { ok: true }])); },
      async close() {},
    }),
  });
  return { hub, opened, checked, done: () => { db.close(); fs.rmSync(tmp, { recursive: true, force: true }); } };
}

test('登录 and 登录体检 open only the platforms the brand has accounts on', async () => {
  const h = hubWith(() => accounts);
  try {
    const res = await h.hub.login({ brand: '莫扬', targetBrand: '莫扬Moyang' });
    assert.deepEqual(res.platforms, ['bilibili', 'youtube']);
    assert.equal(h.opened.length, 2);
    assert.ok(h.opened.some((u) => u.includes('bilibili.com')) && h.opened.some((u) => u.includes('youtube.com')));
    const doc = await h.hub.doctor({ brand: '莫扬' });
    assert.deepEqual(h.checked, ['bilibili', 'youtube']);
    assert.equal(doc.lines.length, 2);
  } finally { h.done(); }
});

test('a brand with no accounts opens nothing; an unreadable 积微 still lets you log in everywhere', async () => {
  const none = hubWith(() => []);
  try {
    const res = await none.hub.login({ brand: '墨点实验室' });
    assert.deepEqual(res.platforms, []);
    assert.equal(none.opened.length, 0);
    const doc = await none.hub.doctor({ brand: '墨点实验室' });
    assert.equal(none.checked.length, 0);
    assert.match(doc.lines[0], /还没有添加/);
  } finally { none.done(); }
  const broken = hubWith(() => { throw new Error('找不到积微可执行文件'); });
  try {
    const res = await broken.hub.login({ brand: '墨点实验室' });
    assert.equal(res.platforms.length, 7);
  } finally { broken.done(); }
});

test('collecting reads only the added platforms, and skips the browser when there are none', async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m6c-'));
  const db = openSidecarDB(path.join(tmp, 'hub.db'));
  try {
    const empty = await collectBrandTelemetry({
      config: loadConfig(), db, brand: '墨点实验室', accounts: [], notify: async () => {},
      drvFactory: () => { throw new Error('must not open Chrome'); },
    });
    assert.equal(empty.noAccounts, true);
    assert.deepEqual(empty.followers, {});

    const visited = [];
    const res = await collectBrandTelemetry({
      config: loadConfig(), db, brand: '莫扬', targetBrand: '莫扬Moyang', accounts, notify: async () => {},
      drvFactory: () => ({
        sleep: async () => {},
        async ensure() {},
        async withTab(url, fn) { visited.push(url); return fn(1); },
        async evaluate() { return null; },
        async close() {},
      }),
    });
    assert.deepEqual(res.platforms, ['bilibili', 'youtube']);
    assert.deepEqual(Object.keys(res.followers).sort(), ['bilibili', 'youtube']);
    assert.ok(visited.every((u) => /bilibili|youtube/.test(u)), `opened ${visited.join(', ')}`);
  } finally {
    db.close();
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});
