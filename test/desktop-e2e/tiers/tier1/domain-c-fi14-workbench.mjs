import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { checkLayoutGeometry, SKETCHBOOK_TOKENS, verifyThemeTokens } from '../../lib/visual.mjs';
import { buildAppSeedFromWorkbenchState, installAppMockBridge } from '../../lib/app-mock-bridge.mjs';

const PLATFORMS_WITHOUT_PUBLIC_PLAYS = new Set(['抖音', '小红书', '视频号']);
const MINIMUM_PEERS = 3;
const ALLOWED_PLAYBACK_RATES = [0.5, 1, 1.25, 1.5, 2];
const COMMENT_STOPWORDS = new Set([
  '这个', '那个', '就是', '什么', '我们', '你们', '他们', '可以', '没有',
  '还是', '觉得', '一下', '评论', '回复', '视频', '老师', 'up主', '怎么', '请问', '为什么',
]);

function loadWorkbenchFixture(ctx) {
  return JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'domain-c-workbench.json'), 'utf8'));
}

function loadStateV2(ctx) {
  return JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
}

export function seedIsolatedWorkbenchState(ctx, { targetDir = ctx.sandboxRoot, overrides = {} } = {}) {
  const fx = loadWorkbenchFixture(ctx);
  const state = loadStateV2(ctx);

  const reviewAccs = fx.reviewFixture.accounts;
  const existingAccIds = new Set(state.accounts.map((a) => a.id));
  for (const acc of reviewAccs) {
    if (!existingAccIds.has(acc.id)) {
      state.accounts.push({
        ...acc,
        url: '',
        status: 'active',
        notes: '',
        ownerScope: 'owned',
        sourceKind: 'manual',
        sourceRef: 'domain-c-fixture',
      });
    }
  }

  state.followerWorks ||= {};
  for (const w of fx.reviewFixture.works) {
    state.followerWorks[w.accountID] ||= [];
    if (!state.followerWorks[w.accountID].some((x) => x.id === w.workID || x.workID === w.workID)) {
      state.followerWorks[w.accountID].push({
        id: w.workID,
        title: w.title,
        caption: w.caption,
        url: w.url,
        publishedAt: Math.floor(Date.parse(w.publishedAt) / 1000),
        fetchedAt: Math.floor(Date.parse('2026-11-25T00:00:00Z') / 1000),
        views: w.views,
        likes: w.likes,
        comments: w.comments,
        shares: w.shares,
        collects: w.collects,
      });
    }
  }

  state.workReviews = { ...state.workReviews, ...fx.reviewFixture.initialReviews };
  state.followerWorkHistory ||= {};
  for (const [workID, samples] of Object.entries(fx.reviewFixture.growthHistory || {})) {
    state.followerWorkHistory.acc_bili_rev_01 ||= {};
    state.followerWorkHistory.acc_bili_rev_01[workID] = samples;
  }

  for (const s of fx.scheduleFixture.schedules) {
    if (!state.publishSchedules.some((x) => x.id === s.id)) {
      state.publishSchedules.push({ ...s, platforms: [...new Set(s.platforms)] });
    }
  }

  if (!state.benchmarkAccounts.some((b) => b.id === fx.benchmarkFixture.blogger.id)) {
    state.benchmarkAccounts.push({
      id: fx.benchmarkFixture.blogger.id,
      platform: fx.benchmarkFixture.blogger.platform,
      binding: fx.benchmarkFixture.blogger.binding,
      name: fx.benchmarkFixture.blogger.name,
      url: fx.benchmarkFixture.blogger.url,
      addedAt: '2026-11-24T12:00:00Z',
    });
  }

  if (typeof overrides.transform === 'function') {
    overrides.transform(state, fx);
  }
  if (overrides.workReviews) {
    state.workReviews = { ...state.workReviews, ...overrides.workReviews };
  }
  if (overrides.publishSchedules) {
    state.publishSchedules = overrides.publishSchedules;
  }
  if (overrides.benchmarkVideos) {
    state.benchmarkVideos = overrides.benchmarkVideos;
  }
  if (overrides.benchmarkAccounts) {
    state.benchmarkAccounts = overrides.benchmarkAccounts;
  }

  state.coreMeta.stateHash = ctx.canonical.canonicalStateHash(state);
  fs.mkdirSync(targetDir, { recursive: true, mode: 0o700 });
  const statePath = path.join(targetDir, 'state.json');
  fs.writeFileSync(statePath, JSON.stringify(state, null, 2), { encoding: 'utf8', mode: 0o600 });
  return { statePath, state };
}

async function installWorkbenchCorsBridge(page, baseUrls = {}) {
  const allowedOrigins = new Set(
    Object.values(baseUrls || {})
      .filter(Boolean)
      .map((u) => {
        try { return new URL(u).origin; } catch { return null; }
      })
      .filter(Boolean),
  );
  if (allowedOrigins.size === 0) return;

  await page.route('http://127.0.0.1:*/**', async (route) => {
    const req = route.request();
    let origin = null;
    try { origin = new URL(req.url()).origin; } catch { return route.fallback(); }
    if (!allowedOrigins.has(origin)) return route.fallback();

    const corsHeaders = {
      'access-control-allow-origin': '*',
      'access-control-allow-methods': 'GET, POST, PUT, DELETE, OPTIONS',
      'access-control-allow-headers': '*',
      'access-control-expose-headers': 'content-range, accept-ranges, content-length',
    };
    if (req.method() === 'OPTIONS') {
      return route.fulfill({ status: 204, headers: corsHeaders, body: '' });
    }
    try {
      const headers = {};
      for (const [k, v] of Object.entries(req.headers())) {
        const lower = k.toLowerCase();
        if (lower === 'x-inchwise-referer') {
          headers.referer = v;
          continue;
        }
        if (['host', 'content-length', 'origin', 'referer'].includes(lower)) continue;
        headers[k] = v;
      }
      const postData = req.postDataBuffer();
      const upstreamRes = await fetch(req.url(), {
        method: req.method(),
        headers,
        body: postData && postData.length > 0 ? postData : undefined,
        redirect: 'manual',
      });
      if (upstreamRes.status >= 300 && upstreamRes.status < 400) {
        const loc = upstreamRes.headers.get('location');
        if (loc) {
          const nextUrl = new URL(loc, req.url());
          const h = nextUrl.hostname.replace(/^\[|\]$/g, '').toLowerCase();
          const isPriv = h === 'localhost' || h.endsWith('.localhost') || h === '0.0.0.0' || h === '::1'
            || h.startsWith('127.') || h.startsWith('10.') || h.startsWith('192.168.')
            || h.startsWith('169.254.') || /^172\.(1[6-9]|2\d|3[01])\./.test(h)
            || /^f[cd]/i.test(h) || /^fe[89ab]/i.test(h) || h.startsWith('::ffff:');
          if (isPriv) {
            return route.fulfill({
              status: 403,
              headers: { ...corsHeaders, 'content-type': 'application/json' },
              body: JSON.stringify({ error: { code: 'SSRF_BLOCKED_REDIRECT', message: `SSRF_BLOCKED_REDIRECT:${nextUrl.hostname}` } }),
            });
          }
        }
      }
      const buf = Buffer.from(await upstreamRes.arrayBuffer());
      const resHeaders = { ...corsHeaders };
      for (const hName of ['content-type', 'content-range', 'accept-ranges', 'content-length']) {
        const val = upstreamRes.headers.get(hName);
        if (val) resHeaders[hName] = val;
      }
      return route.fulfill({ status: upstreamRes.status, headers: resHeaders, body: buf });
    } catch (err) {
      return route.fulfill({
        status: 502,
        headers: { ...corsHeaders, 'content-type': 'application/json' },
        body: JSON.stringify({ error: { code: 'MOCK_BRIDGE_ERROR', message: String(err) } }),
      });
    }
  });
}

export async function ensureWorkbenchAppMode(
  ctx,
  { route = '/', themeCheck = true, seedOverrides = {}, uiAssertions = null, postLaunchCheck = null } = {},
) {
  if (ctx.mode !== 'app') return { active: false };

  // Unconditionally enforce --mode app target contract AND require --ui-url for FI-14 workbench UI verification
  const spec = await ctx.appDriver.verifyBinaryLaunchContract();
  if (!ctx.appDriver.uiUrl) {
    throw new Error('--mode app requires --ui-url <url> for FI-14 workbench UI verification');
  }

  const { statePath } = seedIsolatedWorkbenchState(ctx, { targetDir: ctx.sandboxRoot, overrides: seedOverrides });
  const fx = loadWorkbenchFixture(ctx);
  const appSeed = buildAppSeedFromWorkbenchState(fx, seedOverrides);

  if (ctx.appDriver.appBin) {
    const { child } = await ctx.appDriver.launchAppProcess({ extraEnv: seedOverrides.env || {} });
    let exitedCode = null;
    let exitedSignal = null;
    let spawnError = null;
    let stderr = '';
    child.stderr?.on('data', (c) => { stderr += c.toString('utf8'); });
    const closePromise = new Promise((resolve) => {
      child.once('error', (err) => {
        spawnError = err;
        resolve(-1);
      });
      child.once('close', (code, signal) => {
        exitedCode = code;
        exitedSignal = signal;
        resolve(code);
      });
    });

    try {
      await Promise.race([
        closePromise,
        new Promise((resolve) => setTimeout(resolve, 1200)),
      ]);
      if (spawnError) {
        throw new Error(`--app-bin spawn failed: ${spawnError.message}`);
      }
      if (exitedCode !== null && exitedCode !== 0) {
        throw new Error(`--app-bin exited prematurely with status ${exitedCode}: ${stderr}`);
      }
      if (exitedSignal !== null) {
        throw new Error(`--app-bin terminated prematurely by signal ${exitedSignal}: ${stderr}`);
      }
    } finally {
      if (exitedCode === null && exitedSignal === null && !spawnError) {
        try { child.kill('SIGTERM'); } catch {}
        await Promise.race([
          closePromise,
          new Promise((resolve) => setTimeout(() => {
            try { child.kill('SIGKILL'); } catch {}
            resolve();
          }, 800)),
        ]);
      }
    }

    assert.equal(fs.existsSync(statePath), true, 'Isolated state.json missing after --app-bin run');
    const persisted = JSON.parse(fs.readFileSync(statePath, 'utf8'));
    ctx.assert.stateV2Envelope(persisted, 'app-mode isolated state.json');
    if (postLaunchCheck) {
      await postLaunchCheck({ spec, statePath, persisted });
    }
  }

  const targetUrl = new URL(route, ctx.appDriver.uiUrl).href;
  for (const theme of ['light', 'dark']) {
    await ctx.appDriver.withPage({ colorScheme: theme }, async (page) => {
      await page.emulateMedia({ colorScheme: theme });
      await installWorkbenchCorsBridge(page, ctx.mocks?.baseUrls);
      await installAppMockBridge(page, { seed: appSeed, baseUrls: ctx.mocks?.baseUrls || {} });
      await page.goto(targetUrl, { waitUntil: 'domcontentloaded', timeout: 15000 });
      await page.waitForSelector('#root > *', { timeout: 10000 });
      await page.waitForTimeout(120);
      if (themeCheck) {
        await checkLayoutGeometry(page, { theme });
      }
      if (uiAssertions) {
        await uiAssertions(page, theme);
      }
    });
  }

  return { active: true, spec, statePath };
}

function computeMedian(values) {
  if (!values.length) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid];
}

function reviewBasis(work) {
  if (work.views != null || work.likes == null) {
    return { label: '播放', value: work.views ?? null };
  }
  return { label: '赞', value: work.likes };
}

function computeWorkComparison(work, allWorks) {
  const basis = reviewBasis(work).label;
  const countOf = (w) => {
    const b = reviewBasis(w);
    return b.label === basis ? b.value : null;
  };
  const peers = allWorks.filter((w) => w.accountID === work.accountID && w.id !== work.id && (countOf(w) ?? 0) > 0);
  const enough = peers.length >= MINIMUM_PEERS;
  const own = countOf(work);
  const rank = own != null && enough ? 1 + peers.filter((p) => (countOf(p) ?? 0) > own).length : null;
  const medianCount = enough ? computeMedian(peers.map((p) => countOf(p))) : null;
  return { basis, peerCount: peers.length, rank, medianCount };
}

function computeVersus(own, median) {
  if (!(median > 0) || !Number.isFinite(own) || !Number.isFinite(median)) return { text: '', tone: 0 };
  const ratio = own / median;
  const change = ratio - 1;
  if (!Number.isFinite(change)) return { text: '', tone: 0 };
  if (Math.abs(change) < 0.05) return { text: '持平', tone: 0 };
  if (change * 100 >= 99.5) {
    return { text: ratio >= 1000 ? '999+ 倍' : `${ratio.toFixed(1)} 倍`, tone: 1 };
  }
  const pct = Math.round(Math.abs(change) * 100);
  const tone = Math.abs(change) >= 0.2 ? (change > 0 ? 1 : -1) : 0;
  return { text: `${change > 0 ? '高' : '低'} ${pct}%`, tone };
}

function buildGrowthCurve(samples, publishedAtISO, metric = 'views') {
  const publishedMs = Date.parse(publishedAtISO);
  const anchorWithinSec = 2 * 86400;
  const points = samples
    .filter((s) => s[metric] != null)
    .map((s) => ({
      age: Math.max((Date.parse(s.at) - publishedMs) / 1000, 0),
      value: Number(s[metric]),
    }))
    .sort((a, b) => a.age - b.age);
  if (!points.length) return null;
  if (points[0].age > 0 && points[0].age <= anchorWithinSec) {
    points.unshift({ age: 0, value: 0 });
  }
  return {
    points,
    age: points[points.length - 1].age,
    valueAt(age) {
      if (age < points[0].age || age > points[points.length - 1].age) return null;
      const upper = points.findIndex((p) => p.age >= age);
      if (upper < 0) return null;
      const b = points[upper];
      if (upper === 0 || b.age === age) return b.value;
      const a = points[upper - 1];
      return a.value + ((b.value - a.value) * (age - a.age)) / Math.max(b.age - a.age, 1);
    },
  };
}

export function stepReviewSelection(works, currentWorkId, delta, { focusedTagName = '' } = {}) {
  if (!works.length) return null;
  const focused = String(focusedTagName || '').toUpperCase();
  if (focused === 'TEXTAREA' || focused === 'INPUT' || focused === 'SELECT') {
    return currentWorkId;
  }
  const idx = works.findIndex((w) => w.workID === currentWorkId || w.id === currentWorkId);
  const currentIdx = idx >= 0 ? idx : 0;
  const nextIdx = Math.max(0, Math.min(works.length - 1, currentIdx + delta));
  return works[nextIdx].workID ?? works[nextIdx].id;
}

export function computeReviewProgress(works, reviews) {
  const total = works.length;
  const reviewed = works.filter((w) => {
    const r = reviews?.[w.workID] || reviews?.[w.id];
    return Boolean(r && (String(r.shortcomings || '').trim() || String(r.improvements || '').trim()));
  }).length;
  const left = Math.max(0, total - reviewed);
  const fraction = total > 0 ? reviewed / total : 0;
  const celebration = total > 0 && left === 0 ? '全部写完了 🎉' : null;
  return { reviewed, total, left, fraction, celebration };
}

export function extractLocalCommentInsights(comments) {
  const entries = (comments || []).flatMap((c) => [c, ...(c.replies || [])]);
  const counts = new Map();
  const questionMatches = [];
  const segmenter = new Intl.Segmenter('zh-CN', { granularity: 'word' });

  for (const entry of entries) {
    const text = String(entry?.text || '').trim();
    if (!text) continue;
    if (/[？?]|怎么|为什么|请问|如何|哪[里个]/.test(text)) {
      questionMatches.push(entry);
    }
    const perComment = new Set();
    for (const seg of segmenter.segment(text)) {
      if (!seg.isWordLike) continue;
      const tok = seg.segment.trim().toLowerCase();
      if (tok.length < 2) continue;
      if (/^\d+$/.test(tok)) continue;
      if (COMMENT_STOPWORDS.has(tok)) continue;
      perComment.add(tok);
    }
    for (const tok of perComment) {
      counts.set(tok, (counts.get(tok) || 0) + 1);
    }
  }

  const keywords = [...counts.entries()]
    .filter(([, count]) => count >= 2)
    .map(([word, count]) => ({ word, count }))
    .sort((a, b) => (b.count - a.count) || (b.word.length - a.word.length) || a.word.localeCompare(b.word));

  return { entryCount: entries.length, keywords, questionMatches };
}

export function updateSchedule(schedules, id, patch) {
  let updated = false;
  const next = schedules.map((s) => {
    if (s.id !== id) return s;
    updated = true;
    return {
      ...s,
      ...patch,
      platforms: patch.platforms ? [...new Set(patch.platforms)] : s.platforms,
      updatedAt: patch.updatedAt || '2026-12-21T09:00:00Z',
    };
  });
  if (!updated) throw new Error(`Schedule not found: ${id}`);
  return next;
}

export function deleteSchedule(schedules, id) {
  const next = schedules.filter((s) => s.id !== id);
  if (next.length === schedules.length) throw new Error(`Schedule not found: ${id}`);
  return next;
}

export function createPlayerControlsModel({ duration = 185, initialRate = 1 } = {}) {
  let rate = initialRate;
  let currentTime = 0;

  const formatTimecode = (sec) => {
    const s = Math.max(0, Math.floor(sec));
    if (s < 3600) {
      return `${String(Math.floor(s / 60)).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`;
    }
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    const r = s % 60;
    return `${h}:${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}`;
  };

  return {
    allowedRates: [...ALLOWED_PLAYBACK_RATES],
    get rate() { return rate; },
    get currentTime() { return currentTime; },
    setRate(nextRate) {
      if (!ALLOWED_PLAYBACK_RATES.includes(nextRate)) {
        throw new Error(`Unsupported playback rate: ${nextRate}`);
      }
      rate = nextRate;
      return rate;
    },
    seekTo(sec) {
      if (!Number.isFinite(sec)) throw new Error('Invalid seek time');
      currentTime = Math.max(0, Math.min(duration, sec));
      return currentTime;
    },
    seekBy(deltaSec) {
      currentTime = Math.max(0, Math.min(duration, currentTime + deltaSec));
      return currentTime;
    },
    insertTimecode(existingNotes = '') {
      const stamp = `[${formatTimecode(currentTime)}]`;
      return existingNotes ? `${existingNotes}\n${stamp} ` : `${stamp} `;
    },
  };
}

export function parseCivilDayMs(dayStr) {
  const m = String(dayStr || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!m) return null;
  const y = Number(m[1]);
  const mo = Number(m[2]);
  const d = Number(m[3]);
  const ms = Date.UTC(y, mo - 1, d);
  const dt = new Date(ms);
  if (dt.getUTCFullYear() !== y || dt.getUTCMonth() + 1 !== mo || dt.getUTCDate() !== d) return null;
  return ms;
}

export function reconcileSchedules(schedules, works) {
  const pairs = [];
  for (const s of schedules) {
    const schedMs = parseCivilDayMs(s.scheduledDay);
    if (schedMs == null) continue;
    const cleanTitle = s.title.trim().toLowerCase();
    for (const platform of s.platforms) {
      for (const w of works) {
        if (w.brand !== s.brand || w.platform !== platform || !w.publishedAt) continue;
        const explicit = Boolean(s.linkedWorkID && (s.linkedWorkID === w.id || s.linkedWorkID === w.workID));
        const workMs = parseCivilDayMs(w.publishedAt.slice(0, 10));
        const dayDistance = workMs == null ? Number.MAX_SAFE_INTEGER : Math.round(Math.abs(workMs - schedMs) / 86400000);
        if (!explicit && dayDistance > 1) continue;
        const wTitle = w.title.trim().toLowerCase();
        const titleScore = wTitle === cleanTitle ? 3 : (cleanTitle && (wTitle.includes(cleanTitle) || cleanTitle.includes(wTitle)) ? 2 : 0);
        pairs.push({
          scheduleID: s.id,
          platform,
          work: w,
          score: (explicit ? 10 : 0) + titleScore + (dayDistance === 0 ? 1 : 0),
          dayDistance,
          scheduleDay: s.scheduledDay,
        });
      }
    }
  }
  pairs.sort((a, b) => (
    (b.score - a.score)
    || (a.dayDistance - b.dayDistance)
    || a.scheduleDay.localeCompare(b.scheduleDay)
    || a.scheduleID.localeCompare(b.scheduleID)
    || a.work.id.localeCompare(b.work.id)
  ));
  const consumedWorkIDs = new Set();
  const matched = {};
  for (const p of pairs) {
    if (consumedWorkIDs.has(p.work.id)) continue;
    if (matched[p.scheduleID]?.[p.platform]) continue;
    consumedWorkIDs.add(p.work.id);
    matched[p.scheduleID] ||= {};
    matched[p.scheduleID][p.platform] = p.work;
  }
  return { matched, consumedWorkIDs };
}

export function extractBenchmarkVideoLink(input) {
  if (Buffer.byteLength(String(input || ''), 'utf8') > 8192) {
    throw new Error('分享文案太长，请只粘贴作品链接。');
  }
  const urlMatches = String(input || '').match(/https?:\/\/[^\s<>\u3000-\u303F，。！？；：“”‘’「」『』【】《》()（）\[\]"]+/gi) || [];
  const parsed = [];
  for (const raw0 of urlMatches) {
    const raw = raw0.replace(/[.,;!]+$/, '');
    let u;
    try { u = new URL(raw); } catch { continue; }
    if (!['http:', 'https:'].includes(u.protocol) || u.username || u.password) continue;
    if (u.port && u.port !== (u.protocol === 'http:' ? '80' : '443')) continue;
    const host = u.hostname.toLowerCase();
    if (host === 'localhost' || host === '127.0.0.1' || host.startsWith('169.254.')) continue;
    u.protocol = 'https:';
    u.port = '';
    const p = u.pathname;
    const domain = (d) => host === d || host.endsWith(`.${d}`);
    if (domain('douyin.com')) {
      const m = p.match(/^\/(?:video|note)\/([0-9]+)(?:\/|$)/);
      const modal = u.searchParams.get('modal_id');
      const id = m?.[1] || (/^[0-9]+$/.test(modal || '') ? modal : null);
      if (id) { parsed.push({ platform: '抖音', canonicalID: id, url: u.toString() }); continue; }
    }
    if (domain('bilibili.com')) {
      const m = p.match(/^\/video\/(BV[A-Za-z0-9]+|av[0-9]+)(?:\/|$)/);
      if (m) { parsed.push({ platform: 'B站', canonicalID: m[1], url: u.toString() }); continue; }
    }
    if (domain('xiaohongshu.com')) {
      const m = p.match(/^\/(?:explore|discovery\/item)\/([^/?#]+)(?:\/|$)/);
      if (m) { parsed.push({ platform: '小红书', canonicalID: m[1], url: u.toString() }); continue; }
    }
    if (host === 'youtu.be' || domain('youtube.com')) {
      const m = host === 'youtu.be' ? p.match(/^\/([A-Za-z0-9_-]{1,64})(?:\/|$)/) : (p === '/watch' ? [null, u.searchParams.get('v')] : p.match(/^\/(?:shorts|live)\/([A-Za-z0-9_-]{1,64})(?:\/|$)/));
      if (m?.[1]) { parsed.push({ platform: 'YouTube', canonicalID: m[1], url: u.toString() }); continue; }
    }
    if (domain('tiktok.com')) {
      const m = p.match(/^\/(?:@[^/?#]+\/)?video\/([0-9]+)(?:\/|$)/);
      if (m) { parsed.push({ platform: 'TikTok', canonicalID: m[1], url: u.toString() }); continue; }
    }
    if (host === 'weixin.qq.com') {
      const m = p.match(/^\/sph\/([^/?#]+)(?:\/|$)/);
      if (m) { parsed.push({ platform: '视频号', canonicalID: m[1], url: u.toString() }); continue; }
    }
  }
  if (!parsed.length) throw new Error('未识别到受支持的视频链接');
  const ids = new Set(parsed.map((x) => `${x.platform}|${x.canonicalID ?? x.url}`));
  if (ids.size !== 1) throw new Error('一次只添加一个视频，请保留要学习的那条链接。');
  return parsed[0];
}

export function extractBenchmarkTimestamps(text) {
  const re = /[\[【](\d{1,3}):(\d{2})(?::(\d{2}))?[\]】]/g;
  const out = [];
  let m;
  while ((m = re.exec(text)) !== null) {
    const first = Number(m[1]);
    const secondPart = Number(m[2]);
    const hasHour = m[3] !== undefined;
    const hour = hasHour ? first : 0;
    const minute = hasHour ? secondPart : first;
    const second = hasHour ? Number(m[3]) : secondPart;
    if (hasHour && minute >= 60) continue;
    if (second >= 60) continue;
    const total = hour * 3600 + minute * 60 + second;
    const label = total < 3600
      ? `${String(Math.floor(total / 60)).padStart(2, '0')}:${String(total % 60).padStart(2, '0')}`
      : `${Math.floor(total / 3600)}:${String(Math.floor((total % 3600) / 60)).padStart(2, '0')}:${String(total % 60).padStart(2, '0')}`;
    out.push({ seconds: total, label });
  }
  return out;
}

export function buildWorkbenchSketchbookHtml(theme, pageTitle, statsText, primaryLabel, bodyExtrasHtml = '', scriptJs = '') {
  const t = SKETCHBOOK_TOKENS[theme];
  return `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><style>
    html, body { margin: 0; padding: 24px; background: ${t.paper}; color: ${t.ink}; font-family: -apple-system, sans-serif; }
    .sketch-card { background: ${t.cardPaper}; border: 1px solid ${t.ink}; border-radius: 10px; padding: 16px; max-width: 760px; }
    .stat-value { font-variant-numeric: tabular-nums; font-size: 24px; font-weight: 600; }
    .muted { color: ${t.inkMuted}; }
    .toolbar { display: flex; gap: 10px; margin: 12px 0; flex-wrap: wrap; }
    button { min-height: 32px; min-width: 84px; padding: 6px 12px; border: 1px solid ${t.ink}; border-radius: 6px; background: ${t.subtlePaper}; color: ${t.ink}; }
    .btn-primary { background: ${t.brandBlue}; color: #111111; font-weight: 600; }
    .row { padding: 8px 10px; border-bottom: 1px solid ${t.inkMuted}; cursor: pointer; }
    .row.active { background: ${t.subtlePaper}; font-weight: 600; }
    textarea { width: 100%; min-height: 84px; background: ${t.paper}; color: ${t.ink}; border: 1px solid ${t.ink}; border-radius: 6px; padding: 8px; }
  </style></head><body><main>
    <section class="sketch-card" data-card>
      <h1>${pageTitle}</h1>
      <div class="stat-value" data-stat>${statsText}</div>
      <p class="muted">Inchwise Sketchbook 工作台 (${theme})</p>
      <div class="toolbar">
        <button type="button">全部</button>
        <button type="button">待复盘</button>
        <button type="button" class="btn-primary" data-primary="true">${primaryLabel}</button>
      </div>
      ${bodyExtrasHtml}
    </section>
  </main>${scriptJs ? `<script>${scriptJs}</script>` : ''}</body></html>`;
}

export const cases = [
  {
    id: 'FI-14-T1-01',
    feature: 'FI-14',
    tier: 1,
    title: 'Review: progress counter, completion celebration, filters/search/↑↓ nav, median verdict (播放 vs 赞) & growth curve',
    tags: ['fi-14', 'review', 'median', 'growth-curve', 'visual'],
    async run(ctx) {
      const fx = loadWorkbenchFixture(ctx);
      const { works, growthHistory, initialReviews } = fx.reviewFixture;

      // Progress calculation & completion celebration
      const partialProgress = computeReviewProgress(works, initialReviews);
      assert.equal(partialProgress.reviewed, 2);
      assert.equal(partialProgress.total, 8);
      assert.equal(partialProgress.left, 6);
      assert.equal(partialProgress.celebration, null);

      const allReviews = Object.fromEntries(
        works.map((w) => [w.workID, { shortcomings: '复盘短板', improvements: '复盘改进' }]),
      );
      const doneProgress = computeReviewProgress(works, allReviews);
      assert.equal(doneProgress.reviewed, 8);
      assert.equal(doneProgress.left, 0);
      assert.equal(doneProgress.fraction, 1);
      assert.equal(doneProgress.celebration, '全部写完了 🎉');

      // Filter: 待复盘 + search + ↑↓ selection stepping & clamp + textarea ignore
      const unreviewed = works.filter((w) => !initialReviews[w.workID]);
      assert.equal(unreviewed.length, 6);
      const searched = works.filter((w) => w.title.includes('效率工具') || w.caption.includes('效率工具'));
      assert.equal(searched.length, 1);
      assert.equal(searched[0].workID, 'BV1rev0001');

      assert.equal(stepReviewSelection(works, 'BV1rev0001', 1), 'BV1rev0002');
      assert.equal(stepReviewSelection(works, 'BV1rev0001', -1), 'BV1rev0001', 'ArrowUp at index 0 must clamp');
      assert.equal(stepReviewSelection(works, 'dy_work_04', 1), 'dy_work_04', 'ArrowDown at last index must clamp');
      assert.equal(
        stepReviewSelection(works, 'BV1rev0001', 1, { focusedTagName: 'TEXTAREA' }),
        'BV1rev0001',
        'ArrowDown inside textarea must not steal selection',
      );

      // Median verdict: B站 uses 播放 (minimumPeers=3)
      const biliTop = works.find((w) => w.workID === 'BV1rev0001');
      const biliCmp = computeWorkComparison(biliTop, works);
      assert.equal(biliCmp.basis, '播放');
      assert.equal(biliCmp.peerCount, 3);
      assert.equal(biliCmp.rank, 1);
      assert.equal(biliCmp.medianCount, 10000);
      const biliVerdict = computeVersus(biliTop.views, biliCmp.medianCount);
      assert.equal(biliVerdict.text, '2.6 倍');
      assert.equal(biliVerdict.tone, 1);

      const biliLow = works.find((w) => w.workID === 'BV1rev0004');
      const lowCmp = computeWorkComparison(biliLow, works);
      const lowVerdict = computeVersus(biliLow.views, lowCmp.medianCount);
      assert.equal(lowVerdict.tone, -1);
      assert.match(lowVerdict.text, /^低 \d+%$/);

      // 抖音 private plays -> platformsWithoutPublicPlays uses 赞
      assert.equal(PLATFORMS_WITHOUT_PUBLIC_PLAYS.has('抖音'), true);
      const dyTop = works.find((w) => w.workID === 'dy_work_01');
      const dyCmp = computeWorkComparison(dyTop, works);
      assert.equal(dyCmp.basis, '赞');
      assert.equal(dyCmp.medianCount, 800);
      assert.equal(computeVersus(dyTop.likes, dyCmp.medianCount).text, '2.3 倍');

      // Age-matched growth curve with 2d zero-anchor & linear interpolation
      const curves = works
        .filter((w) => w.accountID === 'acc_bili_rev_01' && growthHistory[w.workID])
        .map((w) => ({ workID: w.workID, curve: buildGrowthCurve(growthHistory[w.workID], w.publishedAt, 'views') }));
      const targetCurve = curves.find((c) => c.workID === 'BV1rev0001').curve;
      assert.equal(targetCurve.points[0].age, 0);
      assert.equal(targetCurve.points[0].value, 0);
      const peerValsAtDay2 = curves.filter((c) => c.workID !== 'BV1rev0001').map((c) => c.curve.valueAt(2 * 86400));
      assert.equal(peerValsAtDay2.filter((v) => v != null).length, 3);
      assert.equal(computeMedian(peerValsAtDay2), 6400);

      // Interactive Sketchbook Light/Dark verification in Playwright (with ↑/↓ row stepping)
      verifyThemeTokens(SKETCHBOOK_TOKENS.light, 'light');
      verifyThemeTokens(SKETCHBOOK_TOKENS.dark, 'dark');
      const reviewExtras = `
        <div id="work-list" tabindex="0">
          <div class="row active" data-work="BV1rev0001">第1期：效率工具对比评测</div>
          <div class="row" data-work="BV1rev0002">第2期：工作流避坑指南</div>
        </div>
        <div id="selected-work" data-testid="selected-work">BV1rev0001</div>`;
      const reviewScript = `
        let idx = 0;
        const rows = Array.from(document.querySelectorAll('#work-list .row'));
        document.addEventListener('keydown', (e) => {
          if (e.key === 'ArrowDown') idx = Math.min(rows.length - 1, idx + 1);
          if (e.key === 'ArrowUp') idx = Math.max(0, idx - 1);
          rows.forEach((r, i) => r.classList.toggle('active', i === idx));
          document.getElementById('selected-work').textContent = rows[idx].dataset.work;
        });`;
      for (const theme of ['light', 'dark']) {
        await ctx.appDriver.withPage(
          {
            html: buildWorkbenchSketchbookHtml(theme, '复盘工作台', `已复盘 ${partialProgress.reviewed} / ${partialProgress.total} · 还剩 ${partialProgress.left} 条`, '保存复盘', reviewExtras, reviewScript),
            colorScheme: theme,
          },
          async (page) => {
            await checkLayoutGeometry(page, { theme });
            await page.keyboard.press('ArrowDown');
            assert.equal(await page.locator('[data-testid="selected-work"]').textContent(), 'BV1rev0002');
            await page.keyboard.press('ArrowUp');
            assert.equal(await page.locator('[data-testid="selected-work"]').textContent(), 'BV1rev0001');
          },
        );
      }

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/review',
        uiAssertions: async (page) => {
          await page.waitForSelector('[data-testid="review-page"]', { state: 'visible' });
          const bodyText = await page.locator('body').innerText();
          assert.match(bodyText, /复盘|待复盘|已复盘/);
          assert.match(bodyText, /\d+\s*\/\s*\d+|还剩|全部写完了/);
          const searchInput = page.locator('[data-testid="review-search-input"]');
          await searchInput.waitFor({ state: 'visible', timeout: 3000 });
          await searchInput.fill('效率工具');
          assert.match(await page.locator('[data-testid="review-page"]').innerText(), /效率工具/);
        },
      });

      return `review counter=${partialProgress.reviewed}/${partialProgress.total}, done=${doneProgress.celebration}, bili=${biliVerdict.text}, douyin=${dyCmp.basis}`;
    },
  },
  {
    id: 'FI-14-T1-02',
    feature: 'FI-14',
    tier: 1,
    title: 'Review: HTTP 206 Range video playback, local word/question insights & DeepSeek AI one-click fill',
    tags: ['fi-14', 'review', 'media-range', 'deepseek', 'comments'],
    async run(ctx) {
      const aiSamples = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'ai-insights-samples.json'), 'utf8'));
      const { baseUrls, env, mocks } = ctx.mocks;

      // 1. Local Range video playback check (206 Partial Content)
      const headRes = await fetch(`${baseUrls.media}/video/sample.mp4`, { method: 'HEAD' });
      ctx.assert.httpStatus(headRes, 200, 'media video HEAD');
      assert.equal(headRes.headers.get('accept-ranges'), 'bytes');

      const rangeRes = await fetch(`${baseUrls.media}/video/sample.mp4`, { headers: { Range: 'bytes=0-255' } });
      ctx.assert.httpStatus(rangeRes, 206, 'media video Range 206');
      assert.equal(rangeRes.headers.get('content-range'), `bytes 0-255/${mocks.media.videoBytes}`);
      const rangeBuf = Buffer.from(await rangeRes.arrayBuffer());
      assert.equal(rangeBuf.byteLength, 256);

      // 2. Local comment insights (insightMinimum = 5): word-frequency (词频) + question detection
      const fiveComments = [
        ...aiSamples.comments,
        { id: 'c4', author: '匿名D', authorId: 'uid_9005', text: '请问 Windows 端怎么配置教程？字号能否调大', likes: 15, replies: [] },
        { id: 'c5', author: '匿名E', authorId: 'uid_9006', text: '很干货，为什么不早点出配置教程？另外建议放大字号 仅此一次', likes: 22, replies: [] },
      ];
      const localInsight = extractLocalCommentInsights(fiveComments);
      assert.ok(localInsight.entryCount >= 5, 'Must satisfy insightMinimum = 5');
      assert.equal(localInsight.questionMatches.length, 2);
      const topWords = localInsight.keywords.map((k) => k.word);
      assert.ok(topWords.includes('配置') || topWords.includes('教程') || topWords.includes('字号'), `Expected shared word-frequency hits, got ${JSON.stringify(localInsight.keywords)}`);
      assert.equal(topWords.includes('评论'), false, 'Stopwords must be excluded from word-frequency');
      assert.equal(topWords.includes('仅此一次'), false, 'Singleton token appearing in only 1 comment must be excluded');

      // 3. DeepSeek AI sanitized request + one-click fill + state.json persistence in --root
      const allEntries = fiveComments.flatMap((c) => [c, ...(c.replies || [])]);
      const sanitizedLines = allEntries.map((c) => `[${c.likes ? `赞 ${c.likes}` : '评论'}] ${c.text.slice(0, 240)}`);
      const dsRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [
            { role: 'system', content: '你是短视频评论区分析助手' },
            { role: 'user', content: `评论样本：\n${sanitizedLines.join('\n')}` },
          ],
        }),
      });
      ctx.assert.httpStatus(dsRes, 200, 'deepseek comment insight');
      const dsBody = await dsRes.json();
      const insight = JSON.parse(dsBody.choices[0].message.content);
      assert.ok(insight.nextImprovement && insight.topicIdeas.length > 0);
      assert.deepEqual(mocks.deepseek.findPrivacyLeaks(fiveComments), [], 'DeepSeek request must not leak author/authorId/ip');

      // Verify one-click fill format & isolated state.json save
      const filledImprovement = `【AI 评论洞察】${insight.nextImprovement}\n下期选题参考：${insight.topicIdeas.join('、')}`;
      const state = loadStateV2(ctx);
      state.workReviews[aiSamples.work.id] = {
        shortcomings: '手机端演示字号偏小',
        improvements: filledImprovement,
        updatedAt: '2026-11-26T06:50:00Z',
      };
      const wsDir = ctx.sandbox.makeRootDir('fi14-review-save');
      const statePath = path.join(wsDir, 'state.json');
      fs.writeFileSync(statePath, JSON.stringify(state, null, 2), 'utf8');
      const reloaded = JSON.parse(fs.readFileSync(statePath, 'utf8'));
      assert.ok(reloaded.workReviews[aiSamples.work.id].improvements.startsWith('【AI 评论洞察】'));

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/review',
        uiAssertions: async (page) => {
          await page.waitForSelector('[data-testid="review-page"]', { state: 'visible' });
          await page.locator('[data-testid="review-row-BV1rev0001"]').click();
          const aiBtn = page.locator('[data-testid="review-comments-ai-btn"]');
          await aiBtn.waitFor({ state: 'visible', timeout: 5000 });
          await aiBtn.click();
          const fillBtn = page.locator('[data-testid="review-ai-fill-btn"]');
          await fillBtn.waitFor({ state: 'visible', timeout: 5000 });
          await fillBtn.click();
          const textareaVal = await page.locator('[data-testid="review-improvements-textarea"]').inputValue();
          assert.ok(textareaVal.includes('【AI 评论洞察】'), `Expected one-click fill in textarea, got: ${textareaVal}`);
        },
      });

      return `range=256B, keywords=${localInsight.keywords.length}, questions=${localInsight.questionMatches.length}, aiLeaks=0`;
    },
  },
  {
    id: 'FI-14-T1-03',
    feature: 'FI-14',
    tier: 1,
    title: 'Schedule: monthly grid CRUD (Create/Read/Update/Delete), deduplicated platforms & ±1 day auto-reconciliation',
    tags: ['fi-14', 'schedule', 'reconcile'],
    async run(ctx) {
      const fx = loadWorkbenchFixture(ctx);
      const state = loadStateV2(ctx);
      const wsDir = ctx.sandbox.makeRootDir('fi14-schedule');
      const statePath = path.join(wsDir, 'state.json');

      // 1. Create + Read + CanonicalJSON parity
      const sched0 = {
        ...fx.scheduleFixture.schedules[0],
        platforms: [...new Set(fx.scheduleFixture.schedules[0].platforms)],
      };
      assert.match(sched0.id, /^sched_/);
      assert.deepEqual(sched0.platforms, ['B站', 'YouTube']);
      assert.ok(['待写稿', '制作中', '已排期'].includes(sched0.status));
      assert.ok(parseCivilDayMs(sched0.scheduledDay) != null);

      state.publishSchedules.push(sched0);
      state.coreMeta.stateHash = ctx.canonical.canonicalStateHash(state);
      fs.writeFileSync(statePath, JSON.stringify(state, null, 2), 'utf8');
      let persisted = JSON.parse(fs.readFileSync(statePath, 'utf8'));
      assert.ok(persisted.publishSchedules.some((s) => s.id === 'sched_dc_01'));
      ctx.assert.canonicalParity(persisted, null, 'schedule create');

      // 2. Update (title, status, scheduledDay, notes) + reload + CanonicalJSON parity
      persisted.publishSchedules = updateSchedule(persisted.publishSchedules, 'sched_dc_01', {
        title: '跨平台效率工具评测（修订）',
        status: '制作中',
        scheduledDay: '2027-01-01',
        notes: '已更新排期备注',
      });
      persisted.coreMeta.stateHash = ctx.canonical.canonicalStateHash(persisted);
      fs.writeFileSync(statePath, JSON.stringify(persisted, null, 2), 'utf8');
      persisted = JSON.parse(fs.readFileSync(statePath, 'utf8'));
      const updatedItem = persisted.publishSchedules.find((s) => s.id === 'sched_dc_01');
      assert.equal(updatedItem.status, '制作中');
      assert.equal(updatedItem.title, '跨平台效率工具评测（修订）');
      assert.equal(updatedItem.scheduledDay, '2027-01-01');
      assert.equal(updatedItem.notes, '已更新排期备注');
      ctx.assert.canonicalParity(persisted, null, 'schedule update');

      // 3. Delete + reload + CanonicalJSON parity
      persisted.publishSchedules = deleteSchedule(persisted.publishSchedules, 'sched_dc_01');
      persisted.coreMeta.stateHash = ctx.canonical.canonicalStateHash(persisted);
      fs.writeFileSync(statePath, JSON.stringify(persisted, null, 2), 'utf8');
      persisted = JSON.parse(fs.readFileSync(statePath, 'utf8'));
      assert.equal(persisted.publishSchedules.some((s) => s.id === 'sched_dc_01'), false, 'Deleted schedule must not persist');
      ctx.assert.canonicalParity(persisted, null, 'schedule delete');

      // 4. ±1 day reconciliation + single-use consumption + overlay removal
      const duplicateWork = {
        id: 'acc_bili_rev_01::BV1cross01',
        workID: 'BV1cross01',
        accountID: 'acc_bili_rev_01',
        brand: '测试品牌甲',
        platform: 'B站',
        title: '跨平台效率工具评测',
        publishedAt: '2027-01-01T10:00:00Z',
      };
      const schedSecond = {
        ...sched0,
        id: 'sched_dc_dup',
        platforms: ['B站'],
        scheduledDay: '2027-01-01',
      };
      const { matched, consumedWorkIDs } = reconcileSchedules([sched0, schedSecond], [duplicateWork]);
      assert.equal(consumedWorkIDs.size, 1, 'Each published work must be consumed at most once');
      assert.equal(Boolean(matched.sched_dc_dup?.['B站']), true, 'Exact day match wins tie-break');
      assert.equal(matched.sched_dc_01?.['B站'], undefined, 'Consumed work cannot double-reconcile');
      const pendingPlatformsForDup = schedSecond.platforms.filter((p) => !matched[schedSecond.id]?.[p]);
      assert.deepEqual(pendingPlatformsForDup, []);

      // Visual check for Schedule monthly grid
      for (const theme of ['light', 'dark']) {
        await ctx.appDriver.withPage(
          { html: buildWorkbenchSketchbookHtml(theme, '排期月历 · 2026年12月', '本月排期 2 条 · 待发布 1', '新建排期'), colorScheme: theme },
          async (page) => checkLayoutGeometry(page, { theme }),
        );
      }

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/schedule',
        uiAssertions: async (page) => {
          await page.waitForSelector('[data-testid="schedule-page"]', { state: 'visible' });
          const newBtn = page.locator('[data-testid="schedule-new-btn"]');
          await newBtn.waitFor({ state: 'visible', timeout: 3000 });
          await newBtn.click();
          const titleInput = page.locator('[data-testid="schedule-title-input"]');
          await titleInput.waitFor({ state: 'visible', timeout: 3000 });
          await titleInput.fill('E2E排期CRUD测试');
          const dyPlat = page.locator('[data-testid="schedule-platform-抖音"]');
          if ((await dyPlat.getAttribute('aria-pressed')) !== 'true') {
            await dyPlat.click();
          }
          await page.click('[data-testid="schedule-modal-submit"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="schedule-page"]')?.textContent?.includes('E2E排期CRUD测试'));
        },
      });

      return `CRUD verified + reconciled single-use work=${[...consumedWorkIDs][0]}`;
    },
  },
  {
    id: 'FI-14-T1-04',
    feature: 'FI-14',
    tier: 1,
    title: 'Benchmark: 6-platform paste-link extraction, playback speeds, ±3s seek clamping & ⌘T [mm:ss] timecodes',
    tags: ['fi-14', 'benchmark', 'links', 'timecodes'],
    async run(ctx) {
      const fx = loadWorkbenchFixture(ctx);

      // 1. 6-platform URL extraction & https normalization
      for (const item of fx.benchmarkFixture.validLinks) {
        const extracted = extractBenchmarkVideoLink(item.input);
        assert.equal(extracted.platform, item.platform);
        assert.equal(extracted.canonicalID, item.expectedCanonicalID);
        assert.ok(extracted.url.startsWith('https://'), 'URL scheme normalized to https');
      }

      // 2. Stateful Player Controls Model (rates, ±3s clamping, ⌘T timecode insertion)
      const player = createPlayerControlsModel({ duration: 185 });
      assert.deepEqual(player.allowedRates, [0.5, 1, 1.25, 1.5, 2]);
      assert.equal(player.setRate(1.5), 1.5);
      assert.throws(() => player.setRate(3), /Unsupported playback rate/);
      assert.throws(() => player.setRate(0), /Unsupported playback rate/);

      player.seekTo(1.5);
      assert.equal(player.seekBy(-3), 0, '-3s seek near start must clamp to 0');
      player.seekTo(10);
      assert.equal(player.seekBy(3), 13, '+3s seek must advance by 3s');
      player.seekTo(183.5);
      assert.equal(player.seekBy(3), 185, '+3s seek near end must clamp to duration');

      player.seekTo(3);
      let notes = player.insertTimecode('');
      assert.equal(notes, '[00:03] ');
      player.seekTo(105);
      notes = player.insertTimecode(`${notes}开场钩子`);
      assert.ok(notes.includes('[01:45]'));

      const notesWithTimecodes = '[00:03] 开场钩子\n[01:45] 转折对比\n【1:02:09】长视频高能段';
      const stamps = extractBenchmarkTimestamps(notesWithTimecodes);
      assert.equal(stamps.length, 3);
      assert.deepEqual(stamps.map((s) => s.seconds), [3, 105, 3729]);
      assert.deepEqual(stamps.map((s) => s.label), ['00:03', '01:45', '1:02:09']);

      // 3. Direct media download check on mock server
      const dlRes = await fetch(`${ctx.mocks.baseUrls.media}/video/sample.mp4`);
      ctx.assert.httpStatus(dlRes, 200, 'benchmark direct video download');
      const dlBuf = Buffer.from(await dlRes.arrayBuffer());
      assert.equal(dlBuf.byteLength, ctx.mocks.mocks.media.videoBytes);
      assert.equal(dlBuf.subarray(4, 8).toString('ascii'), 'ftyp');

      // 4. Interactive Light/Dark Playwright check for speed presets, ±3s seek & ⌘T timecode insert
      const benchExtras = `
        <div class="toolbar">
          <button type="button" id="rate-15">1.5×</button>
          <button type="button" id="seek-back">-3秒</button>
          <button type="button" id="seek-fwd">+3秒</button>
        </div>
        <div id="clock" class="stat-value" data-stat>00:03</div>
        <textarea id="notes" aria-label="拉片笔记"></textarea>`;
      const benchScript = `
        let t = 3; let rate = 1;
        const clock = document.getElementById('clock');
        const notes = document.getElementById('notes');
        const fmt = (s) => String(Math.floor(s/60)).padStart(2,'0')+':'+String(s%60).padStart(2,'0');
        document.getElementById('rate-15').onclick = () => { rate = 1.5; };
        document.getElementById('seek-back').onclick = () => { t = Math.max(0, t - 3); clock.textContent = fmt(t); };
        document.getElementById('seek-fwd').onclick = () => { t = Math.min(185, t + 3); clock.textContent = fmt(t); };
        document.querySelector('[data-primary="true"]').onclick = () => { notes.value += '[' + fmt(t) + '] '; };`;
      for (const theme of ['light', 'dark']) {
        await ctx.appDriver.withPage(
          {
            html: buildWorkbenchSketchbookHtml(theme, '对标拉片库', '1.5× · 00:03 / 03:05', '插时间码 ⌘T', benchExtras, benchScript),
            colorScheme: theme,
          },
          async (page) => {
            await checkLayoutGeometry(page, { theme });
            await page.locator('#seek-fwd').click();
            assert.equal(await page.locator('#clock').textContent(), '00:06');
            await page.locator('#seek-back').click();
            await page.locator('#seek-back').click();
            assert.equal(await page.locator('#clock').textContent(), '00:00');
            await page.locator('[data-primary="true"]').click();
            assert.equal(await page.locator('#notes').inputValue(), '[00:00] ');
          },
        );
      }

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/benchmark',
        uiAssertions: async (page) => {
          await page.waitForSelector('[data-testid="benchmark-page"]', { state: 'visible' });
          await page.click('[data-testid="benchmark-seek-forward"]');
          const stampBtn = page.locator('[data-testid="benchmark-insert-timestamp-btn"]');
          await stampBtn.waitFor({ state: 'visible', timeout: 3000 });
          await stampBtn.click();
          const val = await page.locator('[data-testid="benchmark-notes-textarea"]').inputValue();
          assert.match(val, /\[\d{2}:\d{2}\]/, `Expected [mm:ss] timecode inserted, got: ${val}`);
        },
      });

      return `6 platforms extracted, ±3s/speed/timecode model + ${stamps.length} stamps verified, media=${dlBuf.byteLength}B`;
    },
  },
  {
    id: 'FI-14-T1-05',
    feature: 'FI-14',
    tier: 1,
    title: 'Benchmark: 5-module AI structure breakdown & convert-to-schedule prefill contract',
    tags: ['fi-14', 'benchmark', 'ai-breakdown', 'schedule-prefill'],
    async run(ctx) {
      const aiSamples = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'ai-insights-samples.json'), 'utf8'));
      const { baseUrls, env } = ctx.mocks;

      const dsRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [
            { role: 'system', content: '请按 5 模块拆解视频结构，包含前 3 秒钩子。' },
            { role: 'user', content: `标题：${aiSamples.benchmarkVideo.title}\n逐字稿：${aiSamples.benchmarkVideo.transcript}` },
          ],
        }),
      });
      ctx.assert.httpStatus(dsRes, 200, 'deepseek 5-module breakdown');
      const dsJson = await dsRes.json();
      const breakdown = dsJson.choices[0].message.content;
      const headings = [
        '1. 前 3 秒钩子与留人机制',
        '2. 内容结构与节奏脉络',
        '3. 情绪转折与表达亮点',
        '4. 互动引导与转化设计',
        '5. 可迁移借鉴清单',
      ];
      for (const heading of headings) {
        assert.ok(breakdown.includes(heading), `Breakdown missing heading: ${heading}`);
      }

      // Convert-to-schedule prefill contract
      const state = loadStateV2(ctx);
      const video = state.benchmarkVideos[0];
      const tomorrowDay = new Date(Date.now() + 86400000).toISOString().slice(0, 10);
      const prefill = {
        id: 'sched_from_bench_01',
        title: video.title,
        brand: state.accounts[0].brand,
        platforms: [video.platform],
        scheduledDay: tomorrowDay,
        status: '待写稿',
        notes: `${video.notes.slice(0, 800)}\n\n${breakdown.slice(0, 800)}\n\n参考对标：${video.sourceURL}`,
        benchmarkVideoID: video.id,
        linkedWorkID: null,
        createdAt: new Date().toISOString(),
        updatedAt: new Date().toISOString(),
      };
      assert.equal(prefill.benchmarkVideoID, 'bvid_mock00000001');
      assert.ok(prefill.notes.includes('参考对标：https://www.bilibili.com/video/BV1benchMock01'));

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/benchmark',
        uiAssertions: async (page) => {
          await page.waitForSelector('[data-testid="benchmark-page"]', { state: 'visible' });
          await page.click('[data-testid="study-tab-ai"]');
          const aiBtn = page.locator('[data-testid="benchmark-ai-analyze-btn"]');
          await aiBtn.waitFor({ state: 'visible', timeout: 3000 });
          await aiBtn.click();
          await page.waitForFunction(() => {
            const text = document.querySelector('[data-testid="benchmark-page"]')?.textContent || '';
            return (
              text.includes('1. 前 3 秒钩子与留人机制')
              && text.includes('2. 内容结构与节奏脉络')
              && text.includes('3. 情绪转折与表达亮点')
              && text.includes('4. 互动引导与转化设计')
              && text.includes('5. 可迁移借鉴清单')
            );
          }, { timeout: 5000 });
          await page.click('[data-testid="benchmark-convert-schedule-btn"]');
          await page.waitForSelector('[data-testid="schedule-modal-dialog"][open]', { timeout: 5000 });
          const notesPrefill = await page.locator('[data-testid="schedule-notes-input"]').inputValue();
          assert.ok(
            notesPrefill.includes('参考对标：') || notesPrefill.includes('BV1benchMock01'),
            `Convert-to-schedule prefill missing in notes input, got: ${notesPrefill}`,
          );
        },
      });

      return `5-module breakdown verified (${breakdown.length} chars) + prefill for ${prefill.scheduledDay}`;
    },
  },
  {
    id: 'FI-14-T1-06',
    feature: 'FI-14',
    tier: 1,
    title: 'Benchmark bloggers: add/list bloggers, >=24h settled median & one-click collect deduplication',
    tags: ['fi-14', 'benchmark-bloggers'],
    async run(ctx) {
      const fx = loadWorkbenchFixture(ctx);
      const blogger = fx.benchmarkFixture.blogger;
      const nowMs = Date.parse('2026-11-26T06:00:00Z');

      // Settled works >= 24h old (excludes bw_fresh published 1h ago)
      const settled = blogger.works.filter((w) => (nowMs - Date.parse(w.publishedAt)) >= 86400000);
      assert.equal(settled.length, 3, 'Fresh work <24h old must be excluded from median');
      const medianViews = computeMedian(settled.map((w) => w.views));
      assert.equal(medianViews, 24000);

      // One-click collect to studio without duplicate canonicalID
      const studioVideos = [];
      const collectWork = (w) => {
        const canonicalID = w.id;
        const existing = studioVideos.find((v) => v.platform === blogger.platform && v.canonicalID === canonicalID);
        if (existing) return { created: false, id: existing.id };
        const entry = {
          id: `bvid_${canonicalID}`,
          platform: blogger.platform,
          canonicalID,
          title: w.title,
          sourceBenchmarkAccountID: blogger.id,
        };
        studioVideos.push(entry);
        return { created: true, id: entry.id };
      };

      const first = collectWork(settled[0]);
      const duplicate = collectWork(settled[0]);
      assert.equal(first.created, true);
      assert.equal(duplicate.created, false);
      assert.equal(studioVideos.length, 1);

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/benchmark',
        uiAssertions: async (page) => {
          await page.waitForSelector('[data-testid="benchmark-page"]', { state: 'visible' });
          const bloggerTab = page.locator('[data-testid="benchmark-tab-bloggers"]');
          await bloggerTab.waitFor({ state: 'visible', timeout: 3000 });
          await bloggerTab.click();
          await page.click('[data-testid="benchmark-blogger-row-bench_acc_dc_01"]');
          await page.waitForFunction(() => /24,000|2\.4\s*万|测试对标频道/.test(document.querySelector('[data-testid="benchmark-page"]')?.textContent || ''));
        },
      });

      return `blogger median=${medianViews}, deduplicated studio count=${studioVideos.length}`;
    },
  },
];
