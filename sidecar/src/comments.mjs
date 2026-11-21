import fs from 'node:fs';
import path from 'node:path';
import { SLUG_TO_CN, loadConfig, resolveBrandProfile } from './config.mjs';
import { bilibiliPage, douyinPage, xhsPage, xhsTokensPage, youtubePage } from './comment-pages.mjs';
import {
  accountPlatforms,
  fetchCutLoomAccounts,
  fetchCutLoomAccountWorks,
  matchAccountId,
  resolveCutLoomRoot,
  resolveTargetBrand,
} from './cutloom-bridge.mjs';
import { openSidecarDB } from './db.mjs';
import { ChromeDriver } from './driver.mjs';

/// The platforms whose comments the signed-in pages can read. 视频号, X and Instagram aren't read yet.
export const COMMENT_PLATFORMS = ['bilibili', 'douyin', 'xhs', 'youtube'];

export const DEFAULT_LIMITS = { maxPages: 25, maxReplyPages: 10, pause: 700, xhsRounds: 40, xhsPause: 1600 };

const call = (fn, arg) => `(${fn.toString()})(${JSON.stringify(arg)})`;

/// B站 sends a few characters as HTML entities (「O&#39;Eat」).
export function decodeEntities(text) {
  return String(text || '').replace(/&(#\d+|#x[0-9a-f]+|amp|lt|gt|quot|apos|nbsp);/gi, (m, e) => {
    const named = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' }[e.toLowerCase()];
    if (named) return named;
    const code = e[1].toLowerCase() === 'x' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
    return Number.isFinite(code) && code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : m;
  });
}

/// YouTube's 「3天前」 / 「2 weeks ago」 as a date that far back from `now`: roughly right, and marked as such.
export function approximateTime(text, now = new Date()) {
  const t = String(text || '').replace(/[（(].*?[)）]/g, '').trim().toLowerCase();
  if (!t) return null;
  if (/刚刚|just now/.test(t)) return now.toISOString();
  const m = t.match(/(\d+)\s*(秒|分钟|小时|天|周|个月|月|年|second|minute|hour|day|week|month|year)/);
  if (!m) return null;
  const unit = { 秒: 1, second: 1, 分钟: 60, minute: 60, 小时: 3600, hour: 3600, 天: 86400, day: 86400, 周: 604800, week: 604800,
    个月: 2592000, 月: 2592000, month: 2592000, 年: 31536000, year: 31536000 }[m[2]];
  return new Date(now.getTime() - Number(m[1]) * unit * 1000).toISOString();
}

function tidy(comment, slug, now) {
  const c = { ...comment, text: slug === 'bilibili' ? decodeEntities(comment.text) : comment.text };
  if (!c.time && c.timeText) {
    c.time = approximateTime(c.timeText, now);
    c.timeApproximate = c.time != null;
  }
  if (Array.isArray(c.replies)) c.replies = c.replies.map((r) => tidy(r, slug, now));
  else delete c.replies;
  return c;
}

const safeName = (s) => String(s || '').replace(/[^A-Za-z0-9_.-]/g, '_').slice(0, 120) || '_';

/// Where one work's comments live: inside 积微's own folder, readable by this macOS user only. Commenters' names
/// stay here — nothing sends them to the widget or 飞书.
export function commentFilePath(root, accountId, workId) {
  return path.join(root, 'comments', safeName(accountId), `${safeName(workId)}.json`);
}

export function writeCommentFile(root, record) {
  const file = commentFilePath(root, record.accountId, record.workId);
  for (const dir of [path.join(root, 'comments'), path.dirname(file)]) {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    fs.chmodSync(dir, 0o700);
  }
  const tmp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, `${JSON.stringify(record, null, 2)}\n`, { mode: 0o600 });
  fs.chmodSync(tmp, 0o600);
  fs.renameSync(tmp, file);
  return file;
}

/// Reads each listed work's comments through the platform's signed-in page, one work after another.
export const commentReaders = {
  async bilibili(drv, works, limits) {
    return drv.withTab('https://www.bilibili.com/', async (tab) => {
      const out = {};
      for (const w of works) out[w.id] = await drv.evaluate(tab, call(bilibiliPage, { id: w.id, ...limits })).catch((e) => ({ error: e.message }));
      return out;
    }, { wait: 4000 });
  },
  async douyin(drv, works, limits) {
    return drv.withTab('https://creator.douyin.com/creator-micro/interactive/comment', async (tab) => {
      const out = {};
      for (const w of works) out[w.id] = await drv.evaluate(tab, call(douyinPage, { id: w.id, ...limits })).catch((e) => ({ error: e.message }));
      return out;
    }, { wait: 7000 });
  },
  async youtube(drv, works, limits) {
    const out = {};
    for (const w of works) {
      out[w.id] = await drv.withTab(`https://www.youtube.com/watch?v=${encodeURIComponent(w.id)}`,
        (tab) => drv.evaluate(tab, call(youtubePage, limits)), { wait: 6000 }).catch((e) => ({ error: e.message }));
    }
    return out;
  },
  async xhs(drv, works, limits) {
    const found = await drv.withTab('https://creator.xiaohongshu.com/new/note-manager',
      (tab) => drv.evaluate(tab, call(xhsTokensPage, { ids: works.map((w) => w.id), maxPages: 30, pause: limits.pause })), { wait: 6000 })
      .catch((e) => ({ error: e.message, tokens: {} }));
    const out = {};
    for (const w of works) {
      const t = found.tokens && found.tokens[w.id];
      if (!t) {
        out[w.id] = { error: found.error ? `笔记列表没读到（${found.error}）` : '创作中心的笔记列表里没有这条' };
        continue;
      }
      const url = `https://www.xiaohongshu.com/explore/${encodeURIComponent(w.id)}?xsec_token=${encodeURIComponent(t.token)}&xsec_source=${encodeURIComponent(t.source)}`;
      out[w.id] = await drv.withTab(url, (tab) => drv.evaluate(tab, call(xhsPage, { id: w.id, maxRounds: limits.xhsRounds, pause: limits.xhsPause })),
        { wait: 6000 }).catch((e) => ({ error: e.message }));
    }
    return out;
  },
};

const countAll = (comments) => comments.reduce((n, c) => n + 1 + (c.replies || []).length, 0);

/// Pulls the comments of a brand's works on the platforms it has accounts for in 积微, and writes one file per work.
/// `work` narrows it to one 「platform:workId」 (as 复盘 names a work, e.g. 「B站:BV1…」 or 「bilibili:BV1…」).
export async function collectComments({
  config = loadConfig(),
  db = openSidecarDB(),
  brand,
  targetBrand = null,
  work = null,
  only = null,
  rootOverride,
  drvFactory,
  readers = commentReaders,
  accounts: givenAccounts = null,
  works: givenWorks = null,
  limits = DEFAULT_LIMITS,
  now = new Date(),
} = {}) {
  const profile = resolveBrandProfile(brand, config);
  const accounts = givenAccounts || fetchCutLoomAccounts(config, { rootOverride });
  const accountBrand = targetBrand || resolveTargetBrand(accounts, profile.brand) || profile.brand;
  const [workPlatform, ...rest] = work ? String(work).split(':') : [];
  const workId = work ? rest.join(':') : null;
  const workSlug = workPlatform ? (Object.keys(SLUG_TO_CN).find((s) => s === workPlatform || SLUG_TO_CN[s] === workPlatform) || workPlatform) : null;
  const platforms = accountPlatforms(accounts, accountBrand)
    .filter((id) => COMMENT_PLATFORMS.includes(id) && (!only || only.includes(id)) && (!workSlug || id === workSlug));
  const result = { brand: profile.brand, accountBrand, platforms: {} };
  if (!platforms.length) return { ...result, noAccounts: true };

  const leaseOwner = `comments:${process.pid}:${Date.now()}`;
  if (db.acquireLease && !db.acquireLease(profile.key, leaseOwner, 60 * 60000)) {
    throw new Error(`品牌「${profile.brand}」的专用 Chrome 正被另一个任务使用，这次没有拉评论`);
  }
  const root = resolveCutLoomRoot(config, rootOverride);
  const allWorks = givenWorks || fetchCutLoomAccountWorks(config, { rootOverride });
  const drv = (drvFactory || ((p) => new ChromeDriver(config, p)))({ ...profile, chromeBin: config.chromeBin });
  try {
    await drv.ensure();
    for (const slug of platforms) {
      const accountId = matchAccountId(accounts, accountBrand, slug);
      const summary = { accountId, works: 0, comments: 0, files: 0, truncated: 0, errors: [] };
      result.platforms[slug] = summary;
      if (!accountId) { summary.errors.push('积微里同平台有多个账号，分不清是哪个'); continue; }
      // A count of 0 from the platform: nothing to read. An unknown count (YouTube's list has none): read it.
      const works = (allWorks.find((a) => a.accountId === accountId)?.works || [])
        .filter((w) => (workId ? w.id === workId : w.comments !== 0));
      summary.works = works.length;
      if (!works.length) continue;
      const read = await readers[slug](drv, works, limits).catch((e) => Object.fromEntries(works.map((w) => [w.id, { error: e.message }])));
      for (const w of works) {
        const got = read[w.id];
        if (!got || got.error) { summary.errors.push(`${w.title || w.id}：${(got && got.error) || '没读到'}`.slice(0, 120)); continue; }
        const comments = (got.comments || []).map((c) => tidy(c, slug, now));
        writeCommentFile(root, {
          schemaVersion: 'inchwise-comments.v1',
          platform: SLUG_TO_CN[slug],
          accountId,
          workId: w.id,
          title: w.title || '',
          fetchedAt: now.toISOString(),
          total: got.total ?? null,
          truncated: !!got.truncated,
          closed: !!got.closed,
          comments,
        });
        summary.files += 1;
        summary.comments += countAll(comments);
        if (got.truncated) summary.truncated += 1;
      }
    }
    return result;
  } finally {
    await (drv.shutdownIfStarted ? drv.shutdownIfStarted() : drv.close()).catch(() => {});
    db.releaseLease?.(profile.key, leaseOwner);
  }
}
