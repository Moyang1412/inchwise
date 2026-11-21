import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { loadConfig } from '../src/config.mjs';
import { bilibiliPage, douyinPage, youtubePage } from '../src/comment-pages.mjs';
import { approximateTime, collectComments, commentFilePath, decodeEntities } from '../src/comments.mjs';
import { openSidecarDB } from '../src/db.mjs';

const fast = { maxPages: 5, maxReplyPages: 3, pause: 0 };

/// Runs a page function with `fetch` (and optionally `window`) stubbed, the way the browser would.
async function inPage(fn, arg, { fetch, window } = {}) {
  const saved = { fetch: globalThis.fetch, window: globalThis.window };
  globalThis.fetch = fetch;
  if (window) globalThis.window = window;
  try { return await fn(arg); } finally {
    globalThis.fetch = saved.fetch;
    if (window) globalThis.window = saved.window; else delete globalThis.window;
  }
}
const reply = (body) => async () => ({ json: async () => body });

test('times and text come out the way the app shows them', () => {
  const now = new Date('2026-11-21T00:00:00Z');
  assert.equal(approximateTime('2周前', now), '2026-11-07T00:00:00.000Z');
  assert.equal(approximateTime('7个月前（已修改）', now), new Date(now - 7 * 2592000e3).toISOString());
  assert.equal(approximateTime('3 days ago', now), '2026-11-18T00:00:00.000Z');
  assert.equal(approximateTime('没有时间', now), null);
  assert.equal(decodeEntities('O&#39;Eat &amp; &lt;b&gt; &#x1F600;'), "O'Eat & <b> 😀");
  assert.equal(commentFilePath('/r', 'acct/../x', 'BV:1'), path.join('/r', 'comments', 'acct_.._x', 'BV_1.json'));
});

test('B站 pages through the list, keeps the pinned comment once, and reads each 楼中楼', async () => {
  const calls = [];
  const row = (rpid, rcount = 0) => ({ rpid, mid: 7, member: { uname: `u${rpid}` }, content: { message: `m${rpid}` }, ctime: 1795000000, like: rpid, rcount, reply_control: { location: 'IP属地：河北' } });
  const fetch = async (url) => {
    calls.push(url);
    if (url.includes('/view?')) return { json: async () => ({ code: 0, data: { aid: 42 } }) };
    if (url.includes('/reply/reply?')) return { json: async () => ({ code: 0, data: { replies: [row(900)] } }) };
    const pn = Number(new URL(url).searchParams.get('pn'));
    const list = pn === 1 ? Array.from({ length: 20 }, (_, i) => row(i + 1, i === 0 ? 1 : 0)) : [row(21)];
    return { json: async () => ({ code: 0, data: { page: { acount: 23 }, upper: pn === 1 ? { top: row(5) } : null, replies: list } }) };
  };
  const out = await inPage(bilibiliPage, { id: 'BV1', ...fast }, { fetch });
  assert.equal(out.total, 23);
  assert.equal(out.comments.length, 21, 'the pinned comment is also in the list: once');
  assert.equal(out.comments[0].ip, '河北');
  assert.equal(out.comments.find((c) => c.id === '1').replies[0].author, 'u900');
  assert.ok(calls.every((u) => !/POST|delete|add/i.test(u)), 'only reads');
  const refused = await inPage(bilibiliPage, { id: 'BV1', ...fast }, { fetch: reply({ code: -404, message: '啥都木有' }) });
  assert.equal(refused.error, '啥都木有');
});

test('抖音 follows the cursor and stops at the page cap, saying so', async () => {
  let n = 0;
  const fetch = async (url) => {
    const u = new URL(url, 'https://creator.douyin.com');
    if (u.pathname.endsWith('/reply/')) return { json: async () => ({ status_code: 0, comments: [{ cid: 'r', text: '回', user: { nickname: 'x' } }], has_more: 0 }) };
    n += 1;
    return { json: async () => ({ status_code: 0, total: 999, has_more: 1, cursor: n * 20, comments: [{ cid: `c${n}`, text: 't', create_time: 1795000000, digg_count: 1, reply_comment_total: n === 1 ? 1 : 0, ip_label: '山东', user: { nickname: 'n' } }] }) };
  };
  const out = await inPage(douyinPage, { id: '77', ...fast, maxPages: 3 }, { fetch });
  assert.equal(out.comments.length, 3);
  assert.equal(out.truncated, true);
  assert.equal(out.comments[0].replies.length, 1);
});

test('YouTube reads threads and their replies from the page\'s own continuation calls', async () => {
  const entity = (key, id, replies = '') => ({ entityKey: key, payload: { commentEntityPayload: { properties: { commentId: id, content: { content: `t${id}` }, publishedTime: '3天前' }, author: { displayName: `@a${id}`, channelId: 'c' }, toolbar: { likeCountNotliked: '1.2万', replyCount: replies } } } });
  const fetch = async (_url, opts) => {
    const { continuation } = JSON.parse(opts.body);
    if (continuation === 'top') {
      return { json: async () => ({
        onResponseReceivedEndpoints: [{ reloadContinuationItemsCommand: { continuationItems: [
          { commentsHeaderRenderer: { countText: { runs: [{ text: '3' }, { text: ' 条评论' }] } } },
        ] } }, { reloadContinuationItemsCommand: { continuationItems: [
          { commentThreadRenderer: { commentViewModel: { commentViewModel: { commentKey: 'k1' } }, replies: { commentRepliesRenderer: { contents: [{ continuationItemRenderer: { continuationEndpoint: { continuationCommand: { token: 'rep' } } } }] } } } },
          { commentThreadRenderer: { commentViewModel: { commentViewModel: { commentKey: 'k2' } } } },
        ] } }],
        frameworkUpdates: { entityBatchUpdate: { mutations: [entity('k1', '1', '1'), entity('k2', '2')] } },
      }) };
    }
    return { json: async () => ({
      onResponseReceivedEndpoints: [{ appendContinuationItemsAction: { continuationItems: [{ commentThreadRenderer: { commentViewModel: { commentViewModel: { commentKey: 'k3' } } } }] } }],
      frameworkUpdates: { entityBatchUpdate: { mutations: [entity('k3', '3')] } },
    }) };
  };
  const window = {
    ytcfg: { get: () => ({ client: {} }) },
    ytInitialData: { contents: { itemSectionRenderer: { sectionIdentifier: 'comment-item-section', contents: [{ continuationItemRenderer: { continuationEndpoint: { continuationCommand: { token: 'top' } } } }] } } },
  };
  const out = await inPage(youtubePage, fast, { fetch, window });
  assert.equal(out.total, 3);
  assert.deepEqual(out.comments.map((c) => c.id), ['1', '2']);
  assert.equal(out.comments[0].author, 'a1');
  assert.equal(out.comments[0].likes, 12000);
  assert.deepEqual(out.comments[0].replies.map((r) => r.id), ['3']);
});

test('pulling writes one owner-only file per work, skips works the platform says have no comments, and only for added platforms', async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m7-'));
  const db = openSidecarDB(path.join(tmp, 'hub.db'));
  const root = path.join(tmp, 'root');
  const accounts = [
    { id: 'm_b', brand: '墨点实验室', platform: 'B站', enabled: true },
    { id: 'm_y', brand: '墨点实验室', platform: 'YouTube', enabled: true },
    { id: 'm_c', brand: '墨点实验室', platform: '视频号', enabled: true },
  ];
  const works = [
    { accountId: 'm_b', works: [{ id: 'BV1', title: '有评论', comments: 2 }, { id: 'BV0', title: '没人评论', comments: 0 }] },
    { accountId: 'm_y', works: [{ id: 'yt1', title: 'YouTube 没给数' }] },
  ];
  const asked = {};
  const readers = Object.fromEntries(['bilibili', 'youtube', 'douyin', 'xhs'].map((slug) => [slug, async (_drv, list) => {
    asked[slug] = list.map((w) => w.id);
    return Object.fromEntries(list.map((w) => [w.id, slug === 'youtube'
      ? { error: '页面没有加载完' }
      : { total: 2, comments: [{ id: '1', author: '某人', text: 'A&amp;B', time: null, timeText: '2天前', replies: [{ id: '2', author: '另一人', text: '回', replies: undefined }] }] }]));
  }]));
  const drv = { async ensure() {}, async close() {} };
  try {
    const out = await collectComments({
      config: loadConfig(), db, brand: '墨点实验室', rootOverride: root, accounts, works, readers, drvFactory: () => drv,
      now: new Date('2026-11-21T00:00:00Z'),
    });
    assert.deepEqual(Object.keys(out.platforms), ['bilibili', 'youtube'], '视频号 isn\'t readable yet; 抖音/小红书 have no account');
    assert.deepEqual(asked.bilibili, ['BV1']);
    assert.deepEqual(asked.youtube, ['yt1']);
    assert.equal(out.platforms.bilibili.files, 1);
    assert.equal(out.platforms.bilibili.comments, 2);
    assert.match(out.platforms.youtube.errors[0], /YouTube 没给数：页面没有加载完/);

    const file = commentFilePath(root, 'm_b', 'BV1');
    const saved = JSON.parse(fs.readFileSync(file, 'utf8'));
    assert.equal(saved.comments[0].text, 'A&B');
    assert.equal(saved.comments[0].timeApproximate, true);
    assert.equal(saved.comments[0].time, '2026-11-19T00:00:00.000Z');
    assert.equal(fs.statSync(file).mode & 0o777, 0o600);
    assert.equal(fs.statSync(path.dirname(file)).mode & 0o777, 0o700);
    assert.equal(fs.statSync(path.join(root, 'comments')).mode & 0o777, 0o700);

    // One work: only that one is read.
    const one = await collectComments({
      config: loadConfig(), db, brand: '墨点实验室', work: 'B站:BV0', rootOverride: root, accounts, works, readers, drvFactory: () => drv,
    });
    assert.deepEqual(Object.keys(one.platforms), ['bilibili']);
    assert.deepEqual(asked.bilibili, ['BV0']);

    const none = await collectComments({ config: loadConfig(), db, brand: '墨点实验室', accounts: [], works, readers, drvFactory: () => { throw new Error('must not open Chrome'); } });
    assert.equal(none.noAccounts, true);
  } finally {
    db.close();
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('B站 keeps paging past a page B站 sent short (a folded comment), up to the count it gave', async () => {
  const row = (rpid) => ({ rpid, member: { uname: 'u' }, content: { message: 'm' }, ctime: 1795000000 });
  const fetch = async (url) => {
    if (url.includes('/view?')) return { json: async () => ({ code: 0, data: { aid: 1 } }) };
    const pn = Number(new URL(url).searchParams.get('pn'));
    const pages = { 1: 19, 2: 20, 3: 3 };
    const start = { 1: 0, 2: 19, 3: 39 }[pn] ?? 99;
    const list = Array.from({ length: pages[pn] || 0 }, (_, i) => row(start + i + 1));
    return { json: async () => ({ code: 0, data: { page: { count: 42, acount: 42 }, replies: list } }) };
  };
  const out = await inPage(bilibiliPage, { id: 'BV1', ...fast }, { fetch });
  assert.equal(out.comments.length, 42);
  assert.equal(out.truncated, false);
});
