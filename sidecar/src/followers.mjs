import { ALL_PLATFORMS } from './config.mjs';
import { sleep as defaultSleep } from './driver.mjs';
import { douyinFansPage, youtubeSubscribersPage, youtubeTotals } from './follower-pages.mjs';
import { parseMetricNumber } from './metrics.mjs';

const dayOf = (d) => {
  const x = new Date(d);
  return `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`;
};
export const localTodayDay = () => dayOf(Date.now());
const call = (fn, arg = {}) => `(${fn.toString()})(${JSON.stringify(arg)})`;
const get = (u) => `fetch(${JSON.stringify(u)},{credentials:'include'}).then(r=>r.json())`;
const SHADOW_TEXT = `(()=>{const R=document.querySelector('wujie-app')&&document.querySelector('wujie-app').shadowRoot;if(!R)return '';const w=document.createTreeWalker(R,NodeFilter.SHOW_TEXT);let s=[],x;while(x=w.nextNode()){const p=x.parentElement;if(p&&/STYLE|SCRIPT/.test(p.tagName))continue;const v=x.textContent.trim().replace(/\\s+/g,' ');if(v)s.push(v)}return s.join(' | ')})()`;

export const followerCollectors = {
  async bilibili(drv) {
    const r = await drv.withTab('https://member.bilibili.com/platform/home', (t) => (
      drv.evaluate(t, `Promise.all([${get('/x/web/index/stat')},${get('/x/web/data/v2/overview/stat/graph?period=2&s_locale=zh_CN&type=fan')}]).then(([a,b])=>({total:a.data&&a.data.total_fans,inc:a.data&&a.data.incr_fans,tend:(b.data&&b.data.tendency)||[]}))`)
    ));
    return r && r.total != null ? {
      total: r.total,
      todayNet: r.inc || 0,
      history: (r.tend || []).map((x) => ({ day: dayOf(x.date_key * 1000), net: x.total_inc })),
    } : null;
  },

  async douyin(drv) {
    const sleep = drv.sleep || defaultSleep;
    const r = await drv.withTab('https://creator.douyin.com/creator-micro/home', async (t) => {
      await sleep(3000);
      const total = await drv.evaluate(t, `${get('/web/api/media/user/info/')}.then(x=>x.user&&x.user.follower_count)`);
      const observedAt = new Date().toISOString();
      // The last 30 days' totals; without them today's count still counts.
      const past = total != null ? await drv.evaluate(t, call(douyinFansPage)).catch((e) => ({ error: String(e.message || e).slice(0, 80) })) : null;
      return { total, past, observedAt };
    });
    if (!r || r.total == null) return null;
    return { total: r.total, observedAt: r.observedAt, history: (r.past && r.past.days) || [], ...(r.past && r.past.error ? { historyError: r.past.error } : {}) };
  },

  async xhs(drv) {
    const sleep = drv.sleep || defaultSleep;
    const r = await drv.withTab('https://creator.xiaohongshu.com/statistics/fans-data', async (t) => {
      await sleep(3000);
      return drv.evaluate(t, `${get('/api/galaxy/creator/data/fans/overall_new')}.then(x=>{const d=x.data.thirty,m=(a)=>Object.fromEntries((a||[]).map(i=>[i.date,i.count]));const g=m(d.rise_fans_list),l=m(d.leave_fans_list);return {total:d.fans_count,list:(d.fans_list||[]).map(i=>({date:i.date,total:i.count,gain:g[i.date],loss:l[i.date]}))}})`);
    });
    return r && r.total != null ? {
      total: r.total,
      history: (r.list || []).map((x) => ({ day: dayOf(x.date), total: x.total })),
    } : null;
  },

  async channels(drv) {
    const sleep = drv.sleep || defaultSleep;
    const text = await drv.withTab('https://channels.weixin.qq.com/platform/statistic/follower', async (t) => {
      for (let i = 0; i < 8; i++) {
        await sleep(2000);
        const s = await drv.evaluate(t, SHADOW_TEXT).catch(() => '');
        if (/关注者总数 \| \d/.test(s) && /\d{4}\/\d+\/\d+ \|/.test(s)) return s;
      }
      return drv.evaluate(t, SHADOW_TEXT);
    }, { wait: 9000 });
    const total = parseMetricNumber(((text || '').match(/关注者总数 \| ([\d,.万]+)/) || [])[1]);
    if (total == null) return null;
    const history = [...String(text || '').matchAll(/(\d{4})\/(\d{1,2})\/(\d{1,2}) \| (-?[\d,]+) \| ([\d,]+) \| ([\d,]+) \| ([\d,]+)/g)]
      .map((m) => ({
        day: `${m[1]}-${m[2].padStart(2, '0')}-${m[3].padStart(2, '0')}`,
        total: parseMetricNumber(m[7]),
      }));
    return { total, history };
  },

  async youtube(drv) {
    const sleep = drv.sleep || defaultSleep;
    const r = await drv.withTab('https://studio.youtube.com/', async (t) => {
      let text = '';
      for (let i = 0; i < 8 && !text; i++) {
        await sleep(2500);
        const s = await drv.evaluate(t, `document.body.innerText`).catch(() => '');
        if (/当前订阅人数|Current subscribers/.test(s)) text = s;
      }
      // When the count was read, not when the history after it finished (that can be past midnight).
      const observedAt = new Date().toISOString();
      // Then 数据分析's daily changes, for the days before today.
      const read = () => drv.evaluate(t, call(youtubeSubscribersPage, { days: 90 })).catch((e) => ({ error: String(e.message || e).slice(0, 80) }));
      let past = text ? await read() : null;
      // Studio sometimes reloads the tab under the read: once more on the page it settled on.
      if (past && /navigated|closed/.test(past.error || '')) { await sleep(4000); past = await read(); }
      return { text, past, observedAt };
    }, { wait: 9000 });
    const total = parseMetricNumber(((r && r.text) || '').match(/(?:当前订阅人数|Current subscribers)\s*\n?\s*([\d,.]+\s*[万KM]?)/)?.[1]);
    if (total == null) return null;
    const past = r.past && !r.past.error && Array.isArray(r.past.days) ? youtubeTotals(r.past) : [];
    return { total, observedAt: r.observedAt, history: past, ...(r.past && r.past.error ? { historyError: r.past.error } : {}) };
  },

  async x(drv, profile) {
    if (!profile?.xHandle) return null;
    const sleep = drv.sleep || defaultSleep;
    const s = await drv.withTab(`https://x.com/${profile.xHandle}`, async (t) => {
      for (let i = 0; i < 6; i++) {
        await sleep(2000);
        const v = await drv.evaluate(t, `(document.querySelector('a[href$="/verified_followers"],a[href$="/followers"]')||{}).innerText||''`).catch(() => '');
        if (v) return v;
      }
      return '';
    }, { wait: 9000 });
    const total = parseMetricNumber(String(s || '').replace(/\n/g, ' '));
    return total != null ? { total, history: [] } : null;
  },

  async instagram(drv) {
    const sleep = drv.sleep || defaultSleep;
    const n = await drv.withTab('https://www.instagram.com/', async (t) => {
      let u = null;
      for (let i = 0; i < 8 && !u; i++) {
        await sleep(2000);
        u = await drv.evaluate(t, `(()=>{const i=[...document.querySelectorAll('a[href] img[alt]')].find(i=>/的头像|profile picture/i.test(i.alt)&&i.getBoundingClientRect().x<150);return i?i.closest('a').getAttribute('href'):null})()`).catch(() => null);
      }
      if (!u) return null;
      await drv.evaluate(t, `(location.href=${JSON.stringify(u)},1)`);
      for (let i = 0; i < 8; i++) {
        await sleep(2500);
        const v = await drv.evaluate(t, `(document.body.innerText.match(/([\\d,.]+\\s*[万KM]?)\\s*(?:粉丝|位粉丝|followers)/i)||[])[1]||''`).catch(() => '');
        if (v) return v;
      }
      return null;
    }, { wait: 6000 });
    const total = parseMetricNumber(n);
    return total != null ? { total, history: [] } : null;
  },
};

export function resolveFollowerSeries(rawResult, todayDay = localTodayDay()) {
  if (!rawResult || rawResult.total == null) return [];
  const entries = [{ day: todayDay, total: Math.round(rawResult.total) }];
  const hist = (rawResult.history || [])
    .filter((h) => h.day && h.day < todayDay)
    .sort((a, b) => (a.day < b.day ? 1 : -1));

  if (hist.length && hist[0].total == null) {
    // Walking back by each day's change is right only across consecutive days: stop at the first missing one.
    const dayBefore = (day) => new Date(Date.parse(`${day}T00:00:00Z`) - 86400e3).toISOString().slice(0, 10);
    let running = Math.round(rawResult.total) - Number(rawResult.todayNet || 0);
    let expected = dayBefore(todayDay);
    for (const h of hist) {
      if (h.day !== expected) break;
      h.total = running;
      running -= Number(h.net || 0);
      expected = dayBefore(h.day);
    }
  }
  for (const h of hist) {
    if (h.total != null && Number.isFinite(h.total)) {
      entries.push({ day: h.day, total: Math.max(0, Math.round(h.total)) });
    }
  }
  return entries;
}

export async function scrapeFollowersForProfile(drv, profile, { only = null, skip = [] } = {}) {
  const out = {};
  for (const slug of ALL_PLATFORMS) {
    if ((only && !only.includes(slug)) || skip.includes(slug)) continue;
    const fn = followerCollectors[slug];
    if (!fn) continue;
    try {
      const r = await fn(drv, profile);
      // When the count was read (a reader that reads history after it says so itself), and that moment's local day.
      const observedAt = (r && r.observedAt) || new Date().toISOString();
      out[slug] = r ? { ...r, series: resolveFollowerSeries(r, dayOf(observedAt)), observedAt } : null;
    } catch (e) {
      out[slug] = { error: e.message };
    }
  }
  return out;
}
