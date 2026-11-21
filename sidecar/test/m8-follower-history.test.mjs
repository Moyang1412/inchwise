import assert from 'node:assert/strict';
import test from 'node:test';
import { douyinFansPage, youtubeTotals } from '../src/follower-pages.mjs';
import { followerCollectors, resolveFollowerSeries } from '../src/followers.mjs';

async function withFetch(fetch, fn) {
  const saved = globalThis.fetch;
  globalThis.fetch = fetch;
  try { return await fn(); } finally { globalThis.fetch = saved; }
}

test('抖音 reads each day\'s total from the data center\'s 30-day fan trend', async () => {
  const body = { status_code: 0, metrics: [
    { english_metric_name: 'net_fans_cnt', trends: [{ date_time: '20261119', value: 2 }] },
    { english_metric_name: 'total_fans_cnt', trends: [{ date_time: '20261118', value: null }, { date_time: '20261119', value: 138 }, { date_time: '20261120', value: 140 }, { date_time: 'bad', value: 1 }] },
  ] };
  const out = await withFetch(async () => ({ json: async () => body }), () => douyinFansPage());
  assert.deepEqual(out.days, [{ day: '2026-11-19', total: 138 }, { day: '2026-11-20', total: 140 }]);
  const refused = await withFetch(async () => ({ json: async () => ({ status_code: 5, status_msg: '参数不合法' }) }), () => douyinFansPage());
  assert.equal(refused.error, '参数不合法');
});

test('YouTube\'s daily nets become counts that end at the lifetime net', () => {
  const totals = youtubeTotals({ lifetime: 116, days: [{ day: '2026-11-19', net: 0 }, { day: '2026-11-17', net: 3 }, { day: '2026-11-18', net: -1 }] });
  assert.deepEqual(totals, [{ day: '2026-11-17', total: 117 }, { day: '2026-11-18', total: 116 }, { day: '2026-11-19', total: 116 }]);
});

test('the 抖音 and YouTube readers hand back past days, and today\'s count still counts when the history fails', async () => {
  const drv = (answers) => ({
    sleep: async () => {},
    async withTab(_url, fn) { return fn(1); },
    async evaluate(_tab, expr) {
      const a = answers.shift();
      if (a instanceof Error) throw a;
      return typeof a === 'function' ? a(expr) : a;
    },
  });
  const dy = await followerCollectors.douyin(drv([141, { days: [{ day: '2026-11-20', total: 140 }] }]));
  assert.deepEqual(resolveFollowerSeries(dy, '2026-11-21'), [{ day: '2026-11-21', total: 141 }, { day: '2026-11-20', total: 140 }]);
  const dyBroken = await followerCollectors.douyin(drv([141, new Error('超时')]));
  assert.equal(dyBroken.total, 141);
  assert.deepEqual(dyBroken.history, []);

  const yt = await followerCollectors.youtube(drv(['当前订阅人数\n116', { lifetime: 116, days: [{ day: '2026-11-18', net: 1 }, { day: '2026-11-19', net: 0 }] }]));
  assert.deepEqual(resolveFollowerSeries(yt, '2026-11-21'), [{ day: '2026-11-21', total: 116 }, { day: '2026-11-19', total: 116 }, { day: '2026-11-18', total: 116 }]);
  const ytRefused = await followerCollectors.youtube(drv(['Current subscribers\n2,848', { error: '数据分析没有加载出来' }]));
  assert.equal(ytRefused.total, 2848);
  assert.equal(ytRefused.historyError, '数据分析没有加载出来');
});

test('B站\'s daily changes rebuild only consecutive days back from today', () => {
  const raw = { total: 100, todayNet: 10, history: [{ day: '2026-11-20', net: 5 }, { day: '2026-11-19', net: 3 }, { day: '2026-11-17', net: 2 }] };
  assert.deepEqual(resolveFollowerSeries(raw, '2026-11-21'), [
    { day: '2026-11-21', total: 100 }, { day: '2026-11-20', total: 90 }, { day: '2026-11-19', total: 85 },
  ], 'the 18th is missing: the 17th has no anchor and is left out');
  const late = { total: 100, todayNet: 10, history: [{ day: '2026-11-19', net: 3 }] };
  assert.deepEqual(resolveFollowerSeries(late, '2026-11-21'), [{ day: '2026-11-21', total: 100 }]);
});

test('a count is filed under the day it was read, not the day its history finished', async () => {
  const { scrapeFollowersForProfile } = await import('../src/followers.mjs');
  const saved = followerCollectors.youtube;
  followerCollectors.youtube = async () => ({ total: 5, observedAt: '2026-11-20T15:59:00.000Z', history: [] });
  try {
    const out = await scrapeFollowersForProfile({}, {}, { only: ['youtube'] });
    const local = new Date('2026-11-20T15:59:00.000Z');
    const day = `${local.getFullYear()}-${String(local.getMonth() + 1).padStart(2, '0')}-${String(local.getDate()).padStart(2, '0')}`;
    assert.equal(out.youtube.observedAt, '2026-11-20T15:59:00.000Z');
    assert.equal(out.youtube.series[0].day, day);
  } finally {
    followerCollectors.youtube = saved;
  }
});

test('stopping a run closes the tabs it opened (newest first) and waits for them, within a limit', async () => {
  const { onAbort, runAbortCleanups } = await import('../src/abort.mjs');
  const order = [];
  onAbort(() => order.push('lease'));
  onAbort(() => { order.push('tab'); return new Promise((r) => setTimeout(() => { order.push('tab closed'); r(); }, 10)); });
  onAbort(() => new Promise(() => {}));
  const started = Date.now();
  await runAbortCleanups(200);
  assert.deepEqual(order, ['tab', 'lease', 'tab closed']);
  assert.ok(Date.now() - started < 1000, 'a cleanup that never ends doesn\'t hold the exit');
});
