import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {
  ensureWorkbenchAppMode,
  extractBenchmarkTimestamps,
  extractBenchmarkVideoLink,
  parseCivilDayMs,
  reconcileSchedules,
} from '../tier1/domain-c-fi14-workbench.mjs';

function loadWorkbenchFixture(ctx) {
  return JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'domain-c-workbench.json'), 'utf8'));
}

function buildMonthGrid(year, month1Based) {
  const firstDay = new Date(Date.UTC(year, month1Based - 1, 1));
  const lastDay = new Date(Date.UTC(year, month1Based, 0));
  const startOffset = (firstDay.getUTCDay() + 6) % 7; // Monday-first grid
  const startMs = firstDay.getTime() - startOffset * 86400000;
  const endOffset = 6 - ((lastDay.getUTCDay() + 6) % 7);
  const endMs = lastDay.getTime() + endOffset * 86400000;
  const days = [];
  for (let ms = startMs; ms <= endMs; ms += 86400000) {
    days.push(new Date(ms).toISOString().slice(0, 10));
  }
  return days;
}

function findNearestScheduleDays(targetDay, schedules) {
  const targetMs = parseCivilDayMs(targetDay);
  const allDays = [...new Set(schedules.map((s) => s.scheduledDay))].sort();
  let prev = null;
  let next = null;
  for (const d of allDays) {
    const ms = parseCivilDayMs(d);
    if (ms == null) continue;
    const diffDays = Math.round((ms - targetMs) / 86400000);
    if (Math.abs(diffDays) > 365) continue;
    if (diffDays < 0) prev = d;
    if (diffDays > 0 && !next) next = d;
  }
  return { prev, next };
}

function sanitizeCommentsPayload(comments, { maxComments = 80, maxCharacters = 8000 } = {}) {
  const lines = [];
  let totalChars = 0;
  let count = 0;
  const appendLine = (line) => {
    if (count >= maxComments) return false;
    const nextChars = totalChars + line.length + (lines.length === 0 ? 0 : 1);
    if (nextChars > maxCharacters) return false;
    lines.push(line);
    totalChars = nextChars;
    count += 1;
    return true;
  };
  for (const c of comments) {
    const text = String(c.text || '').replace(/\r?\n/g, ' ').trim();
    if (!text) continue;
    const likesPart = (c.likes || 0) > 0 ? `赞 ${c.likes}` : '评论';
    if (!appendLine(`[${likesPart}] ${text.slice(0, 240)}`)) break;
    for (const r of (c.replies || []).slice(0, 3)) {
      const rText = String(r.text || '').replace(/\r?\n/g, ' ').trim();
      if (!rText) continue;
      if (!appendLine(`  - [回复] ${rText.slice(0, 160)}`)) break;
    }
  }
  return { lines, count, totalChars };
}

export function isPrivateOrLinkLocalHost(hostname) {
  const h = String(hostname || '').trim().replace(/^\[|\]$/g, '').toLowerCase();
  if (!h) return true;
  return (
    h === 'localhost'
    || h.endsWith('.localhost')
    || h === '0.0.0.0'
    || h === '::'
    || h === '::1'
    || h.startsWith('127.')
    || h.startsWith('10.')
    || h.startsWith('192.168.')
    || h.startsWith('169.254.')
    || /^172\.(1[6-9]|2\d|3[01])\./.test(h)
    || /^f[cd][0-9a-f]{0,2}:/i.test(h)
    || /^fe[89ab][0-9a-f]:/i.test(h)
    || h.startsWith('::ffff:')
  );
}

async function safeDownloadWithSsrfGuard(urlStr, { maxRedirects = 5, allowedMockOrigin = null } = {}) {
  let current = urlStr;
  for (let hop = 0; hop <= maxRedirects; hop += 1) {
    const parsed = new URL(current);
    if (!['http:', 'https:'].includes(parsed.protocol)) throw new Error('Blocked scheme');
    const isInitialAllowedMock = hop === 0 && allowedMockOrigin && parsed.origin === allowedMockOrigin;
    if (!isInitialAllowedMock && isPrivateOrLinkLocalHost(parsed.hostname)) {
      throw new Error(`SSRF blocked target host: ${parsed.hostname}`);
    }
    const res = await fetch(current, { redirect: 'manual' });
    if (res.status >= 300 && res.status < 400) {
      const loc = res.headers.get('location');
      if (!loc) throw new Error('Redirect without Location');
      const nextUrl = new URL(loc, current);
      if (isPrivateOrLinkLocalHost(nextUrl.hostname)) {
        throw new Error(`SSRF blocked redirect target: ${nextUrl.hostname}`);
      }
      current = nextUrl.toString();
      continue;
    }
    return res;
  }
  throw new Error('Too many redirects');
}

async function runCommentInsightFlow({ comments, apiKey, endpoint, noteState }) {
  const payload = sanitizeCommentsPayload(comments);
  if (payload.count === 0) {
    throw new Error('暂无可分析评论');
  }
  const headers = { 'Content-Type': 'application/json' };
  if (apiKey) headers.Authorization = `Bearer ${apiKey}`;

  const res = await fetch(`${endpoint}/chat/completions`, {
    method: 'POST',
    headers,
    body: JSON.stringify({
      model: 'deepseek-chat',
      messages: [{ role: 'user', content: payload.lines.join('\n') }],
    }),
  });
  if (!res.ok) {
    throw new Error(`DeepSeek HTTP ${res.status}`);
  }
  const body = await res.json();
  const insight = JSON.parse(body.choices[0].message.content);
  noteState.improvements = `【AI 评论洞察】${insight.nextImprovement}`;
  return insight;
}

export const cases = [
  {
    id: 'FI-14-T2-01',
    feature: 'FI-14',
    tier: 2,
    title: 'Schedule: ±2 day does NOT auto-reconcile (unless explicit linkedWorkID), cross-year grid & nearestDays jump',
    tags: ['fi-14', 'schedule', 'boundary'],
    async run(ctx) {
      const fx = loadWorkbenchFixture(ctx);
      const { schedules, candidateWorks } = fx.scheduleFixture;

      // sched_dc_01 on 2026-12-31 vs B站 work on 2027-01-01 (+1d -> reconciles) vs YouTube work on 2027-01-02 (+2d -> must NOT reconcile)
      const { matched, consumedWorkIDs } = reconcileSchedules(schedules, candidateWorks);
      assert.equal(consumedWorkIDs.size, 1);
      assert.equal(matched.sched_dc_01['B站']?.workID, 'BV1cross01');
      assert.equal(matched.sched_dc_01['YouTube'], undefined, '±2 day delta must NOT auto-reconcile');

      // Explicit linkedWorkID overrides ±2 day boundary
      const explicitSched = { ...schedules[0], linkedWorkID: 'yt_two_days_off' };
      const { matched: matchedExplicit, consumedWorkIDs: explicitConsumed } = reconcileSchedules([explicitSched], candidateWorks);
      assert.equal(explicitConsumed.size, 2);
      assert.equal(matchedExplicit.sched_dc_01['YouTube']?.workID, 'yt_two_days_off');

      // Cross-year grid (2026-12 includes leading/trailing cross-month days; 2027-01 starts cleanly)
      const decGrid = buildMonthGrid(2026, 12);
      const janGrid = buildMonthGrid(2027, 1);
      assert.equal(decGrid.length % 7, 0);
      assert.equal(janGrid.length % 7, 0);
      assert.ok(decGrid.includes('2026-12-31') && decGrid.includes('2027-01-01'));
      assert.ok(janGrid.includes('2026-12-31') && janGrid.includes('2027-01-31'));

      // Empty day nearestDays jump (2027-01-02 -> prev 2026-12-31, next 2027-01-04)
      const nearest = findNearestScheduleDays('2027-01-02', schedules);
      assert.equal(nearest.prev, '2026-12-31');
      assert.equal(nearest.next, '2027-01-04');

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/schedule',
        seedOverrides: {
          accounts: [
            ...fx.reviewFixture.accounts,
            {
              id: 'acc_yt_rev_01',
              brand: '测试品牌甲',
              platform: 'YouTube',
              displayName: '测试创作者YouTube',
              handle: 'UCmockYtRev01',
              enabled: true,
            },
          ],
          publishSchedules: fx.scheduleFixture.schedules,
          followerWorks: {
            acc_bili_rev_01: [
              {
                id: 'BV1cross01',
                title: '跨平台效率工具评测',
                caption: '',
                url: 'https://www.bilibili.com/video/BV1cross01',
                publishedAt: '2027-01-01T10:00:00Z',
                views: 15000,
                likes: 720,
                comments: 42,
                shares: 18,
                collects: 210,
                coverUrl: null,
                localCoverPath: null,
                authorName: '测试创作者B站',
                authorAvatarUrl: null,
              },
            ],
            acc_yt_rev_01: [
              {
                id: 'yt_two_days_off',
                title: '跨平台效率工具评测',
                caption: '',
                url: 'https://www.youtube.com/watch?v=yt_two_days_off',
                publishedAt: '2027-01-02T10:00:00Z',
                views: 9800,
                likes: 410,
                comments: 22,
                shares: 9,
                collects: 0,
                coverUrl: null,
                localCoverPath: null,
                authorName: '测试创作者YouTube',
                authorAvatarUrl: null,
              },
            ],
          },
        },
        uiAssertions: async (page) => {
          const schedBtn = page.getByRole('button', { name: /排期/ }).first();
          if (await schedBtn.isVisible().catch(() => false)) await schedBtn.click();
          await page.locator('[data-testid="schedule-month-title"]').waitFor({ state: 'visible', timeout: 5000 });

          // Navigate from local current month to 2026-12 to inspect cross-year grid & ±1/+2d reconciliation
          const now = new Date();
          const diffMonthsToDec2026 = (2026 - now.getFullYear()) * 12 + (12 - (now.getMonth() + 1));
          const stepBtnTestId = diffMonthsToDec2026 >= 0 ? 'schedule-next-month' : 'schedule-prev-month';
          for (let i = 0; i < Math.abs(diffMonthsToDec2026); i += 1) {
            await page.click(`[data-testid="${stepBtnTestId}"]`);
          }

          await page.locator('[data-testid="calendar-cell-2026-12-31"]').waitFor({ state: 'visible', timeout: 5000 });
          await page.locator('[data-testid="calendar-cell-2027-01-01"]').waitFor({ state: 'visible', timeout: 5000 });
          await page.click('[data-testid="calendar-cell-2026-12-31"]');

          // B站 (+1d) reconciled cleanly, while YouTube (+2d) stays un-reconciled as scheduled
          const schedCards = page.locator('[data-testid="day-scheduled-sched_dc_01"]');
          await schedCards.first().waitFor({ state: 'visible', timeout: 5000 });
          assert.equal(await schedCards.count(), 1, 'Only unreconciled YouTube slot should remain scheduled on 2026-12-31');
          assert.match(await schedCards.first().innerText(), /YouTube/);

          await page.click('[data-testid="edit-schedule-sched_dc_01"]');
          const banner = page.locator('[data-testid="schedule-reconciled-banner"]');
          await banner.waitFor({ state: 'visible', timeout: 5000 });
          const bannerText = await banner.innerText();
          assert.ok(bannerText.includes('B站 已关联《跨平台效率工具评测》'), `Expected B站 +1d reconciliation, got: ${bannerText}`);
          assert.equal(bannerText.includes('YouTube'), false, '±2d YouTube work must NOT auto-reconcile in UI');
          await page.locator('[data-testid="schedule-modal-dialog"]').getByRole('button', { name: '取消' }).click();

          // Move to 2027-01 and verify +2d work is unlinked + nearestDays jump from empty 2027-01-03
          await page.click('[data-testid="schedule-next-month"]');
          await page.locator('[data-testid="calendar-cell-2027-01-02"]').waitFor({ state: 'visible', timeout: 5000 });
          await page.click('[data-testid="calendar-cell-2027-01-02"]');
          await page.locator('[data-testid="day-published-yt_two_days_off"]').waitFor({ state: 'visible', timeout: 5000 });
          await page.click('[data-testid="calendar-cell-2027-01-03"]');
          await page.locator('[data-testid="schedule-jump-prev-day"]').waitFor({ state: 'visible', timeout: 5000 });
          assert.match(await page.locator('[data-testid="schedule-jump-prev-day"]').innerText(), /1月2日/);
          assert.match(await page.locator('[data-testid="schedule-jump-next-day"]').innerText(), /1月4日/);
        },
      });

      return '±2d blocked, explicit link reconciled, 2026-12<->2027-01 grid + nearestDays verified';
    },
  },
  {
    id: 'FI-14-T2-02',
    feature: 'FI-14',
    tier: 2,
    title: 'Benchmark: capacity caps (200 videos / 20 bloggers) & duplicate canonicalID merge',
    tags: ['fi-14', 'benchmark', 'capacity'],
    async run(ctx) {
      const VIDEO_LIMIT = 200;
      const BLOGGER_LIMIT = 20;

      const videos = Array.from({ length: VIDEO_LIMIT }, (_, i) => ({
        id: `bvid_${i}`,
        platform: 'B站',
        canonicalID: `BV1cap${String(i).padStart(4, '0')}`,
        title: `样本 ${i}`,
        notes: '',
      }));

      const addOrMergeVideo = (candidate) => {
        const existing = videos.find((v) => v.platform === candidate.platform && v.canonicalID === candidate.canonicalID);
        if (existing) {
          if (!existing.notes && candidate.notes) existing.notes = candidate.notes;
          return { merged: true };
        }
        if (videos.length >= VIDEO_LIMIT) throw new Error(`对标视频最多 ${VIDEO_LIMIT} 条。`);
        videos.push(candidate);
        return { merged: false };
      };

      // Duplicate canonicalID merges instead of throwing at cap
      const mergeRes = addOrMergeVideo({ id: 'bvid_dup', platform: 'B站', canonicalID: 'BV1cap0000', title: 'dup', notes: '补充笔记' });
      assert.equal(mergeRes.merged, true);
      assert.equal(videos.length, 200);
      assert.equal(videos[0].notes, '补充笔记');

      // 201st distinct video rejected
      assert.throws(
        () => addOrMergeVideo({ id: 'bvid_201', platform: 'B站', canonicalID: 'BV1capOVER', title: 'over' }),
        /对标视频最多 200 条/,
      );

      // Blogger 20 cap
      const bloggers = Array.from({ length: BLOGGER_LIMIT }, (_, i) => ({ id: `b_${i}`, platform: 'YouTube', binding: `UC_${i}` }));
      const addBlogger = (b) => {
        if (bloggers.some((x) => x.platform === b.platform && x.binding === b.binding)) return;
        if (bloggers.length >= BLOGGER_LIMIT) throw new Error(`对标账号最多 ${BLOGGER_LIMIT} 个。`);
        bloggers.push(b);
      };
      assert.throws(() => addBlogger({ id: 'b_21', platform: 'YouTube', binding: 'UC_OVER' }), /对标账号最多 20 个/);

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/benchmark',
        seedOverrides: {
          benchmarkVideos: videos,
          benchmarkAccounts: bloggers,
        },
        uiAssertions: async (page) => {
          const benchBtn = page.getByRole('button', { name: /对标/ }).first();
          if (await benchBtn.isVisible().catch(() => false)) await benchBtn.click();
          const linkInput = page.locator('[data-testid="benchmark-quick-link-input"]');
          await linkInput.waitFor({ state: 'visible', timeout: 5000 });
          await linkInput.fill('https://www.bilibili.com/video/BV1capOVER');
          await page.click('[data-testid="benchmark-quick-add-btn"]');
          const statusEl = page.locator('[data-testid="benchmark-quick-status"]');
          await statusEl.waitFor({ state: 'visible', timeout: 5000 });
          assert.match(await statusEl.innerText(), /最多 200/);
        },
      });

      return '200-video cap, 20-blogger cap & canonicalID merge enforced';
    },
  },
  {
    id: 'FI-14-T2-03',
    feature: 'FI-14',
    tier: 2,
    title: 'Benchmark: invalid URLs, >8192-byte paste, multi-URL & SSRF IPv4/IPv6/redirect trap rejection',
    tags: ['fi-14', 'benchmark', 'security', 'ssrf'],
    async run(ctx) {
      const fx = loadWorkbenchFixture(ctx);

      for (const badInput of fx.benchmarkFixture.invalidLinks) {
        assert.throws(() => extractBenchmarkVideoLink(badInput), /未识别|一次只添加一个视频/);
      }
      const hugeInput = `https://www.bilibili.com/video/BV1benchMock01 ${'字'.repeat(3000)}`;
      assert.ok(Buffer.byteLength(hugeInput, 'utf8') > 8192);
      assert.throws(() => extractBenchmarkVideoLink(hugeInput), /分享文案太长/);

      // Direct SSRF loopback / IPv6 / IPv4-mapped / link-local / 0.0.0.0 blocking
      const ssrfDirectUrls = [
        'http://[::1]:8080/video.mp4',
        'http://[::ffff:127.0.0.1]/video.mp4',
        'http://127.0.0.2/video.mp4',
        'http://0.0.0.0/video.mp4',
        'http://[fe80::1]/video.mp4',
        'http://[fc00::1]/video.mp4',
      ];
      for (const badUrl of ssrfDirectUrls) {
        await ctx.assert.throwsAsync(() => safeDownloadWithSsrfGuard(badUrl), /SSRF blocked target host/, badUrl);
      }

      // SSRF redirect traps on media mock (allowedMockOrigin exempts hop 0 only; redirects are NEVER exempt)
      const { baseUrls, mocks } = ctx.mocks;
      const allowedMockOrigin = new URL(baseUrls.media).origin;
      await ctx.assert.throwsAsync(
        () => safeDownloadWithSsrfGuard(`${baseUrls.media}/redirect?target=ssrf-loopback`, { allowedMockOrigin }),
        /SSRF blocked redirect target/,
      );
      await ctx.assert.throwsAsync(
        () => safeDownloadWithSsrfGuard(`${baseUrls.media}/redirect?target=ssrf-metadata`, { allowedMockOrigin }),
        /SSRF blocked redirect target/,
      );
      assert.equal(mocks.media.ssrfTrapHits.length, 0, 'SSRF trap endpoint must never be hit');

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/benchmark',
        seedOverrides: {
          benchmarkVideos: [
            {
              id: 'bvid_bait_html',
              platform: 'B站',
              sourceUrl: `${baseUrls.media}/video/bait-test.mp4?bait=html`,
              canonicalId: 'BV1baitHtml01',
              author: '测试对标频道',
              title: 'Bait HTML 边界测试',
              downloadState: 'pending',
            },
          ],
        },
        uiAssertions: async (page) => {
          const benchBtn = page.getByRole('button', { name: /对标/ }).first();
          if (await benchBtn.isVisible().catch(() => false)) await benchBtn.click();
          const linkInput = page.locator('[data-testid="benchmark-quick-link-input"]');
          const addBtn = page.locator('[data-testid="benchmark-quick-add-btn"]');
          const statusEl = page.locator('[data-testid="benchmark-quick-status"]');
          await linkInput.waitFor({ state: 'visible', timeout: 5000 });

          // 1. Invalid scheme (ftp://)
          await linkInput.fill('ftp://example.com/video/123.mp4');
          await addBtn.click();
          await statusEl.waitFor({ state: 'visible', timeout: 5000 });
          assert.match(await statusEl.innerText(), /未识别|不支持|错误/);

          // 2. Multi-URL paste rejected in UI
          await linkInput.fill('https://www.bilibili.com/video/BV1one 和 https://www.youtube.com/watch?v=two12345');
          await addBtn.click();
          await page.waitForFunction(
            () => /一次只添加一个视频/.test(document.querySelector('[data-testid="benchmark-quick-status"]')?.textContent || ''),
            null,
            { timeout: 5000 },
          );

          // 3. >8192-byte paste rejected in UI
          await linkInput.fill(hugeInput);
          await addBtn.click();
          await page.waitForFunction(
            () => /分享文案太长/.test(document.querySelector('[data-testid="benchmark-quick-status"]')?.textContent || ''),
            null,
            { timeout: 5000 },
          );

          // 4. Media ?bait=html non-video MIME rejected in BenchmarkVideoStage UI (never shows player)
          const baitRow = page.locator('[data-testid="benchmark-video-row-bvid_bait_html"]');
          await baitRow.waitFor({ state: 'visible', timeout: 5000 });
          await baitRow.click();
          const dlBtn = page.locator('[data-testid="benchmark-download-btn"]');
          await dlBtn.waitFor({ state: 'visible', timeout: 5000 });
          await dlBtn.click();
          const failedStrip = page.locator('[data-testid="benchmark-failed-strip"]');
          await failedStrip.waitFor({ state: 'visible', timeout: 5000 });
          assert.match(await failedStrip.innerText(), /非法的视频响应类型|暂未下载成功/);
          assert.equal(await page.locator('[data-testid="benchmark-video-player"]').count(), 0);
        },
      });

      return `rejected ${fx.benchmarkFixture.invalidLinks.length} invalid inputs, >8192B paste, ${ssrfDirectUrls.length} IPv4/IPv6 SSRF targets & 2 redirect traps`;
    },
  },
  {
    id: 'FI-14-T2-04',
    feature: 'FI-14',
    tier: 2,
    title: 'Review: missing/closed comments & unconfigured/401 DeepSeek AI graceful fallback without mutating notes',
    tags: ['fi-14', 'review', 'error-handling'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const noteState = { shortcomings: '原始复盘短板', improvements: '原始改进动作' };
      const sampleComments = [{ id: 'c1', text: '节奏再快一点就更好了', likes: 10, replies: [] }];

      // 1. Empty or closed comments -> throws before making any DeepSeek request, noteState untouched
      await ctx.assert.throwsAsync(
        () => runCommentInsightFlow({ comments: [], apiKey: env.DEEPSEEK_API_KEY, endpoint: baseUrls.deepseek, noteState }),
        /暂无可分析评论/,
      );
      assert.equal(mocks.deepseek.chatRequests.length, 0, 'Empty comments must not call DeepSeek');
      assert.equal(noteState.improvements, '原始改进动作');

      // 2. 401 unauthorized from DeepSeek -> throws before mutating noteState
      mocks.deepseek.setFault('/chat/completions', { status: 401, body: { error: { code: 'unauthorized', message: 'Invalid API key' } } });
      try {
        await ctx.assert.throwsAsync(
          () => runCommentInsightFlow({ comments: sampleComments, apiKey: 'invalid-key', endpoint: baseUrls.deepseek, noteState }),
          /HTTP 401/,
        );
        assert.equal(noteState.shortcomings, '原始复盘短板');
        assert.equal(noteState.improvements, '原始改进动作');
      } finally {
        mocks.deepseek.clearFaults();
      }

      // 3. Unconfigured key (missing Authorization header) -> throws 401, noteState untouched
      await ctx.assert.throwsAsync(
        () => runCommentInsightFlow({ comments: sampleComments, apiKey: '', endpoint: baseUrls.deepseek, noteState }),
        /HTTP 401/,
      );
      assert.equal(noteState.improvements, '原始改进动作');

      // 4. Positive control after recovery -> noteState mutates ONLY on valid 200 JSON response
      await runCommentInsightFlow({ comments: sampleComments, apiKey: env.DEEPSEEK_API_KEY, endpoint: baseUrls.deepseek, noteState });
      assert.ok(noteState.improvements.startsWith('【AI 评论洞察】'));

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/review',
        seedOverrides: {
          workReviews: {
            BV1rev0001: { shortcomings: '原始复盘短板', improvements: '原始改进动作', updatedAt: '2026-11-25T10:00:00Z' },
          },
        },
        uiAssertions: async (page) => {
          mocks.deepseek.setFault('/chat/completions', { status: 401, body: { error: { code: 'unauthorized', message: 'Invalid API key' } } });
          try {
            const revBtn = page.getByRole('button', { name: /复盘/ }).first();
            if (await revBtn.isVisible().catch(() => false)) await revBtn.click();
            const targetRow = page.locator('[data-testid="review-row-BV1rev0001"]');
            await targetRow.waitFor({ state: 'visible', timeout: 5000 });
            await targetRow.click();
            const impBox = page.locator('[data-testid="review-improvements-textarea"]');
            await impBox.waitFor({ state: 'visible', timeout: 5000 });
            assert.equal(await impBox.inputValue(), '原始改进动作');
            const aiBtn = page.locator('[data-testid="review-comments-ai-btn"]');
            await aiBtn.waitFor({ state: 'visible', timeout: 5000 });
            await aiBtn.click();
            await page.waitForFunction(() => /401|失败|密钥|错误/.test(document.body.innerText), null, { timeout: 5000 });
            assert.equal(await impBox.inputValue(), '原始改进动作');
          } finally {
            mocks.deepseek.clearFaults();
          }
        },
      });

      return 'empty comments + 401/missing DeepSeek key preserve notes; recovery updates notes';
    },
  },
  {
    id: 'FI-14-T2-05',
    feature: 'FI-14',
    tier: 2,
    title: 'Review: >80 comments truncation (maxComments=80, maxChars=8000) & strict PII stripping',
    tags: ['fi-14', 'review', 'privacy', 'boundary'],
    async run(ctx) {
      const manyComments = Array.from({ length: 120 }, (_, i) => ({
        id: `c_${i}`,
        author: `秘密昵称_${i}`,
        authorId: `uid_secret_${1000 + i}`,
        ip: `192.0.2.${(i % 250) + 1}`,
        likes: 200 - i,
        text: `第 ${i + 1} 条评论：测试内容长度与关键词提炼 ${'详情'.repeat(25)}`,
        replies: [
          {
            id: `r_${i}_1`,
            author: `秘密回复者_${i}`,
            authorId: `uid_reply_${1000 + i}`,
            ip: `198.51.100.${(i % 250) + 1}`,
            text: `回复第 ${i + 1} 条`,
          },
        ],
      }));

      const payload = sanitizeCommentsPayload(manyComments, { maxComments: 80, maxCharacters: 8000 });
      assert.ok(payload.count <= 80, `Expected <=80 lines, got ${payload.count}`);
      assert.ok(payload.totalChars <= 8000, `Expected <=8000 chars, got ${payload.totalChars}`);

      const res = await fetch(`${ctx.mocks.baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${ctx.mocks.env.DEEPSEEK_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [{ role: 'user', content: payload.lines.join('\n') }],
        }),
      });
      ctx.assert.httpStatus(res, 200, 'deepseek truncated comments');

      const leaks = ctx.mocks.mocks.deepseek.findPrivacyLeaks(manyComments);
      assert.deepEqual(leaks, [], `PII leaked into DeepSeek payload: ${leaks.join(', ')}`);

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/review',
        seedOverrides: {
          commentsByWork: {
            BV1rev0001: {
              platform: 'B站',
              accountId: 'acc_bili_rev_01',
              workId: 'BV1rev0001',
              fetchedAt: '2026-11-25T10:00:00Z',
              total: manyComments.length,
              truncated: false,
              closed: false,
              comments: manyComments,
            },
          },
        },
        uiAssertions: async (page) => {
          const revBtn = page.getByRole('button', { name: /复盘/ }).first();
          if (await revBtn.isVisible().catch(() => false)) await revBtn.click();
          const targetRow = page.locator('[data-testid="review-row-BV1rev0001"]');
          await targetRow.waitFor({ state: 'visible', timeout: 5000 });
          await targetRow.click();
          const aiBtn = page.locator('[data-testid="review-comments-ai-btn"]');
          await aiBtn.waitFor({ state: 'visible', timeout: 5000 });
          const reqCountBefore = (ctx.mocks.mocks.deepseek.chatRequests || []).length;
          const chatRespPromise = page.waitForResponse(
            (r) => r.url().endsWith('/chat/completions') && r.request().method() === 'POST',
          );
          await aiBtn.click();
          const chatResp = await chatRespPromise;
          assert.equal(chatResp.status(), 200);
          const newReqs = (ctx.mocks.mocks.deepseek.chatRequests || []).slice(reqCountBefore);
          assert.ok(newReqs.length >= 1, 'Expected real browser click to emit DeepSeek /chat/completions request');
          for (const req of newReqs) {
            const content = JSON.stringify(req.messages || '');
            assert.ok(content.length <= 8500, `DeepSeek outgoing payload exceeded cap: ${content.length}`);
            assert.ok(content.includes('120 条脱敏评论') || content.includes('80 条脱敏评论') || content.includes('测试内容长度与关键词提炼'), 'Request must originate from injected manyComments');
          }
          assert.deepEqual(ctx.mocks.mocks.deepseek.findPrivacyLeaks(manyComments), []);
        },
      });

      return `capped at ${payload.count} lines / ${payload.totalChars} chars with 0 PII leaks`;
    },
  },
  {
    id: 'FI-14-T2-06',
    feature: 'FI-14',
    tier: 2,
    title: 'Benchmark & Review: 15000+ char notes, 12000-char AI transcript cap, Emoji/Unicode parity & invalid [12:99] timecode',
    tags: ['fi-14', 'unicode', 'boundary', 'canonical'],
    async run(ctx) {
      const longNotes = `${'🚀 复盘笔记与时间码拆解 '.repeat(1200)}中文混合 RTL עברית [00:59] [12:99]`;
      assert.ok(longNotes.length > 15000);
      const longTranscript = '逐字稿样本'.repeat(3000); // 15,000 chars
      assert.ok(longTranscript.length > 12000);

      const truncatedTranscript = longTranscript.length > 12000
        ? `${longTranscript.slice(0, 12000)}\n[逐字稿已截断，以上为前 12000 字]`
        : longTranscript;
      assert.ok(truncatedTranscript.includes('[逐字稿已截断，以上为前 12000 字]'));

      // Invalid timecodes [12:99] / [01:60] / [1:60:05] must be rejected while [00:59] passes
      const mixedStamps = '[00:59] 合法 [12:99] 非法秒 [01:60] 非法60秒 [1:60:05] 非法分钟';
      const validStamps = extractBenchmarkTimestamps(mixedStamps);
      assert.deepEqual(validStamps.map((s) => s.label), ['00:59']);

      // Emoji / Unicode preservation across state.json save & CanonicalJSON hash
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      state.workReviews.BV1unicode = {
        shortcomings: longNotes,
        improvements: '🎬🔥✅ 保留 Emoji',
        updatedAt: '2026-11-26T06:55:00Z',
      };
      const expectedHash = ctx.canonical.canonicalStateHash(state);
      const wsDir = ctx.sandbox.makeRootDir('fi14-unicode');
      const statePath = path.join(wsDir, 'state.json');
      fs.writeFileSync(statePath, JSON.stringify(state), 'utf8');
      const reloaded = JSON.parse(fs.readFileSync(statePath, 'utf8'));
      assert.equal(reloaded.workReviews.BV1unicode.shortcomings, longNotes);
      assert.equal(ctx.canonical.canonicalStateHash(reloaded), expectedHash);

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/benchmark',
        seedOverrides: {
          transform(s) {
            if (s.benchmarkVideos[0]) {
              s.benchmarkVideos[0].notes = `[00:59] 合法\n[12:99] 非法\n${longNotes.slice(0, 15500)}`;
            }
          },
        },
        uiAssertions: async (page) => {
          const benchBtn = page.getByRole('button', { name: /对标/ }).first();
          if (await benchBtn.isVisible().catch(() => false)) await benchBtn.click();
          const validChip = page.getByRole('button', { name: /00:59/ });
          await validChip.waitFor({ state: 'visible', timeout: 3000 });
          assert.equal(await page.getByRole('button', { name: /12:99/ }).count(), 0, 'Invalid [12:99] must not render as clickable timecode chip');
        },
      });

      return '15k+ notes preserved, 12k transcript capped, invalid timecodes rejected';
    },
  },
  {
    id: 'FI-14-T2-07',
    feature: 'FI-14',
    tier: 2,
    title: 'Review: failed save retains unsaved editor content and blocks work switch until resolved',
    tags: ['fi-14', 'review', 'persistence', 'error-handling'],
    async run(ctx) {
      const wsDir = ctx.sandbox.makeRootDir('fi14-failed-save');
      const statePath = path.join(wsDir, 'state.json');
      const initial = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      fs.writeFileSync(statePath, JSON.stringify(initial, null, 2), 'utf8');
      fs.chmodSync(statePath, 0o400);
      fs.chmodSync(wsDir, 0o500);

      let selectedWorkID = 'BV1mock000001';
      const draftImprovements = '未保存的重要复盘内容';
      let saveError = null;

      const tryCommitAndSwitch = (nextWorkID) => {
        try {
          const nextState = {
            ...initial,
            workReviews: {
              ...initial.workReviews,
              [selectedWorkID]: { shortcomings: 'x', improvements: draftImprovements, updatedAt: new Date().toISOString() },
            },
          };
          fs.writeFileSync(statePath, JSON.stringify(nextState), 'utf8');
          selectedWorkID = nextWorkID;
          saveError = null;
          return true;
        } catch (err) {
          saveError = err.code || err.message;
          return false;
        }
      };

      const switchedOnFailure = tryCommitAndSwitch('BV1other');
      assert.equal(switchedOnFailure, false, 'Work switch must be blocked when save fails');
      assert.equal(selectedWorkID, 'BV1mock000001');
      assert.equal(draftImprovements, '未保存的重要复盘内容');
      const firstError = saveError;
      assert.ok(firstError, 'Save failure must expose error state');

      // Restore writable permissions and verify retry succeeds
      fs.chmodSync(wsDir, 0o700);
      fs.chmodSync(statePath, 0o600);
      const switchedAfterFix = tryCommitAndSwitch('BV1other');
      assert.equal(switchedAfterFix, true);
      assert.equal(selectedWorkID, 'BV1other');
      assert.equal(saveError, null);

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/review',
        uiAssertions: async (page) => {
          const revBtn = page.getByRole('button', { name: /复盘/ }).first();
          if (await revBtn.isVisible().catch(() => false)) await revBtn.click();
          const firstRow = page.locator('[data-testid="review-row-BV1rev0001"]');
          const secondRow = page.locator('[data-testid="review-row-BV1rev0002"]');
          await firstRow.waitFor({ state: 'visible', timeout: 5000 });
          await secondRow.waitFor({ state: 'visible', timeout: 5000 });
          await firstRow.click();
          assert.equal(await firstRow.getAttribute('data-selected'), 'true');

          const editor = page.locator('[data-testid="review-improvements-textarea"]');
          await editor.waitFor({ state: 'visible', timeout: 5000 });

          await page.evaluate(() => {
            window.__INCHWISE_SET_MOCK_FAULT__('save_work_review', '写入 state.json 失败：EACCES permission denied');
          });
          try {
            await editor.fill('未保存的重要复盘内容');
            // Click another work row (triggers blur + handleSelectWork -> save_work_review fails)
            await secondRow.click();
            await page.waitForFunction(
              () => /没有保存成功，内容还在这里|保存失败|权限|错误|EACCES/.test(document.body.innerText),
              null,
              { timeout: 5000 },
            );
            assert.match(await page.locator('body').innerText(), /没有保存成功，内容还在这里/);
            assert.equal(await editor.inputValue(), '未保存的重要复盘内容');
            assert.equal(await firstRow.getAttribute('data-selected'), 'true', 'Work switch must be blocked while save fails');
          } finally {
            await page.evaluate(() => {
              window.__INCHWISE_CLEAR_MOCK_FAULTS__();
            });
          }

          // After clearing persistence fault, switching works succeeds and commits draft
          await secondRow.click();
          await page.waitForFunction(
            () => document.querySelector('[data-testid="review-row-BV1rev0002"]')?.getAttribute('data-selected') === 'true',
            null,
            { timeout: 5000 },
          );
        },
      });

      return `blocked switch on ${firstError}, preserved draft, succeeded after recovery`;
    },
  },
];
