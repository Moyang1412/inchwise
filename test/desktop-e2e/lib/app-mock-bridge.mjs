/**
 * Runtime mock bridge injector for `--mode app` browser verification against `desktop/dist`.
 *
 * Strictly scoped to `--mode app` / Playwright browser sessions where `isTauri()` is `false`
 * (`vite preview` serving real `desktop/dist`). Injects `window.__INCHWISE_MOCK_BRIDGE__` and
 * `window.__INCHWISE_MOCK_SIDECAR__` before page scripts execute, while proxying HTTP calls
 * (Monid, TikHub, DeepSeek) via `fetch()` to `ctx.mocks.baseUrls` so the real mock servers
 * receive and validate genuine network requests.
 */

export function localCivilDateKey(offsetDays = 0) {
  const d = new Date();
  d.setHours(12, 0, 0, 0);
  d.setDate(d.getDate() + offsetDays);
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

export function buildSnapshotsFromSeries(accountId, series, { lagging = false, source = 'monid' } = {}) {
  const arr = Array.isArray(series) ? series : [];
  const endOffset = lagging ? -1 : 0;
  const out = [];
  let seq = 1;
  for (let i = 0; i < arr.length; i += 1) {
    const val = arr[i];
    if (val === null || val === undefined || !Number.isFinite(Number(val))) continue;
    const offset = endOffset - (arr.length - 1 - i);
    const date = localCivilDateKey(offset);
    out.push({
      id: `snap_${accountId}_${seq++}`,
      accountId,
      date,
      followers: Math.round(Number(val)),
      views: null,
      likes: null,
      works: null,
      source,
      capturedAt: `${date}T09:00:00Z`,
      status: 'active',
      submittedBy: 'gateway',
      submittedAt: `${date}T09:00:00Z`,
      decidedAt: `${date}T09:00:00Z`,
      previousValuesNote: '',
    });
  }
  return out;
}

export function buildAppSeedFromDomainBWorkspace(fixture, opts = {}) {
  const {
    withAccounts = true,
    withWorks = true,
    allReviewed = false,
    monidConfigured = true,
    tikhubConfigured = false,
    aiConfigured = true,
    dataSource = 'auto',
    localEnvTools = null,
    backups = [],
    slowRefreshDelayMs = 0,
    extraAccounts = [],
    extraWorks = {},
    agentInboxQueue = null,
    faults = {},
  } = opts;

  const ws = fixture?.workspace || {};
  const accounts = withAccounts
    ? [
        ...(ws.accounts || []).map((a) => ({
          id: a.id,
          brand: a.brand,
          platform: a.platform,
          displayName: a.displayName,
          url: a.platform === 'B站'
            ? `https://space.bilibili.com/${a.handle || '10000001'}`
            : a.platform === 'YouTube'
              ? `https://www.youtube.com/${a.handle || '@mock'}`
              : `https://example.com/${a.handle || a.id}`,
          enabled: true,
          notes: '',
          avatarUrl: null,
        })),
        ...extraAccounts,
      ]
    : [];

  const platformBindings = {};
  const accountSnapshots = [];
  if (withAccounts) {
    for (const a of ws.accounts || []) {
      if (a.handle) {
        platformBindings[a.id] = { id: String(a.handle), platform: a.platform };
      }
      const snaps = buildSnapshotsFromSeries(a.id, a.series30d || [a.followers]);
      if (snaps.length > 0) {
        const last = snaps[snaps.length - 1];
        last.views = a.views ?? null;
        last.likes = a.likes ?? null;
        last.works = a.works ?? null;
        if (snaps.length >= 2 && typeof a.todayDelta === 'number') {
          snaps[snaps.length - 2].followers = Math.max(0, last.followers - a.todayDelta);
        }
      }
      accountSnapshots.push(...snaps);
    }
    for (const p of ws.pendingSnapshots || []) {
      const isOverwrite = p.kind === 'willOverwrite';
      const targetDate = isOverwrite ? localCivilDateKey(-1) : localCivilDateKey(-20);
      if (isOverwrite) {
        const activeOnDay = accountSnapshots.find(
          (s) => s.status === 'active' && s.accountId === p.accountId && s.date === targetDate,
        );
        if (activeOnDay) {
          activeOnDay.capturedAt = `${targetDate}T12:00:00Z`;
        }
      }
      accountSnapshots.push({
        id: p.id,
        accountId: p.accountId,
        date: targetDate,
        followers: p.followers,
        views: p.views ?? null,
        likes: null,
        works: null,
        source: 'sidecar',
        capturedAt: isOverwrite ? `${targetDate}T08:00:00Z` : `${targetDate}T10:00:00Z`,
        status: 'pending',
        submittedBy: p.submittedBy || 'sidecar',
        submittedAt: isOverwrite ? `${targetDate}T08:00:00Z` : `${targetDate}T10:00:00Z`,
        decidedAt: '',
        previousValuesNote: p.previousFollowers ? `覆盖前: ${p.previousFollowers}` : '',
      });
    }
  }

  const followerWorks = {};
  const workReviews = {};
  if (withAccounts && withWorks) {
    const todayIso = new Date().toISOString();
    for (const w of ws.recentWorks || []) {
      const targetAcc = accounts.find((a) => a.platform === w.platform) || accounts[0];
      if (!targetAcc) continue;
      if (!followerWorks[targetAcc.id]) followerWorks[targetAcc.id] = [];
      followerWorks[targetAcc.id].push({
        id: w.id,
        title: w.title,
        caption: '',
        url: w.platform === 'B站' ? `https://www.bilibili.com/video/${w.id}` : `https://youtube.com/watch?v=${w.id}`,
        publishedAt: todayIso,
        views: w.views ?? 0,
        likes: w.likes ?? 0,
        comments: w.comments ?? 0,
        shares: 12,
        collects: 45,
        coverUrl: null,
        localCoverPath: null,
        authorName: targetAcc.displayName,
        authorAvatarUrl: null,
      });
      if (allReviewed) {
        workReviews[w.id] = {
          localVideoPath: null,
          shortcomings: '已完成首轮复盘记录',
          improvements: '下期继续优化前 3 秒钩子',
          updatedAt: todayIso,
          checklist: { step1Compare: 'done', step2Watch: 'done', step3Notes: 'done' },
        };
      }
    }
  }
  for (const [k, v] of Object.entries(extraWorks || {})) {
    followerWorks[k] = v;
  }

  return {
    accounts,
    platformBindings,
    accountSnapshots,
    followerWorks,
    workReviews,
    monidKey: monidConfigured ? 'monid_live_mock_placeholder_0001' : '',
    tikhubKey: tikhubConfigured ? 'tikhub_mock_placeholder_0001' : '',
    aiKey: aiConfigured ? 'sk-mock-placeholder-0001' : '',
    aiBaseUrl: '__MOCK_DEEPSEEK__',
    aiModel: 'deepseek-flash',
    dataSource,
    localEnvTools,
    backups,
    slowRefreshDelayMs,
    agentInboxQueue,
    faults,
  };
}

export function buildAppSeedFromTrayPayload(trayPayload, opts = {}) {
  const rows = trayPayload?.rows || [];
  const accounts = [];
  const platformBindings = {};
  const accountSnapshots = [];

  for (const r of rows) {
    accounts.push({
      id: r.id,
      brand: r.brand,
      platform: r.platform,
      displayName: r.accountName,
      url: `https://example.com/${r.id}`,
      enabled: true,
      notes: '',
      avatarUrl: null,
    });
    platformBindings[r.id] = { id: r.id, platform: r.platform };

    const todayKey = localCivilDateKey(0);
    const yesterdayKey = localCivilDateKey(-1);
    const series = Array.isArray(r.sparkline30d) ? r.sparkline30d : [];
    const snaps = buildSnapshotsFromSeries(r.id, series, { lagging: Boolean(r.lagging) });

    if (snaps.length === 0) {
      // e.g. all-null sparkline fixture: keep a lagging or current active snapshot matching row.followers
      const snapDate = r.lagging ? yesterdayKey : todayKey;
      snaps.push({
        id: `snap_${r.id}_fallback`,
        accountId: r.id,
        date: snapDate,
        followers: r.followers ?? 0,
        views: null,
        likes: null,
        works: null,
        source: 'monid',
        capturedAt: `${snapDate}T09:00:00Z`,
        status: 'active',
        submittedBy: 'gateway',
        submittedAt: `${snapDate}T09:00:00Z`,
        decidedAt: `${snapDate}T09:00:00Z`,
        previousValuesNote: '',
      });
    } else {
      const last = snaps[snaps.length - 1];
      last.followers = r.followers ?? last.followers;
      if (!r.lagging && typeof r.todayDelta === 'number') {
        last.date = todayKey;
        last.capturedAt = `${todayKey}T09:00:00Z`;
        const prev = snaps.length >= 2 ? snaps[snaps.length - 2] : null;
        if (prev) {
          prev.date = yesterdayKey;
          prev.capturedAt = `${yesterdayKey}T09:00:00Z`;
          prev.followers = Math.max(0, last.followers - r.todayDelta);
        } else {
          snaps.unshift({
            id: `snap_${r.id}_yday`,
            accountId: r.id,
            date: yesterdayKey,
            followers: Math.max(0, last.followers - r.todayDelta),
            views: null,
            likes: null,
            works: null,
            source: 'monid',
            capturedAt: `${yesterdayKey}T09:00:00Z`,
            status: 'active',
            submittedBy: 'gateway',
            submittedAt: `${yesterdayKey}T09:00:00Z`,
            decidedAt: `${yesterdayKey}T09:00:00Z`,
            previousValuesNote: '',
          });
        }
      } else if (r.lagging && typeof r.todayDelta === 'number') {
        // Ensure todayDelta check works if needed while preserving lagging snapshot date (< today)
        last.date = yesterdayKey;
      }
    }
    accountSnapshots.push(...snaps);
  }

  return {
    accounts,
    platformBindings,
    accountSnapshots,
    followerWorks: {},
    workReviews: {},
    monidKey: 'monid_live_mock_placeholder_0001',
    tikhubKey: '',
    aiKey: 'sk-mock-placeholder-0001',
    aiBaseUrl: '__MOCK_DEEPSEEK__',
    aiModel: 'deepseek-flash',
    dataSource: 'monid',
    ...opts,
  };
}

export function buildAppSeedFromWorkbenchState(workbenchFixture, seedOverrides = {}) {
  const rev = workbenchFixture?.reviewFixture || {};
  const sched = workbenchFixture?.scheduleFixture || {};
  const bench = workbenchFixture?.benchmarkFixture || {};

  const accounts = (seedOverrides.accounts || rev.accounts || []).map((a) => ({
    id: a.id,
    brand: a.brand,
    platform: a.platform,
    displayName: a.displayName,
    url: a.url || `https://example.com/${a.id}`,
    enabled: a.enabled !== false,
    notes: a.notes || '',
    avatarUrl: null,
  }));

  const platformBindings = {};
  for (const a of rev.accounts || []) {
    if (a.handle) platformBindings[a.id] = { id: String(a.handle), platform: a.platform };
  }

  const followerWorks = {};
  for (const w of rev.works || []) {
    if (!followerWorks[w.accountID]) followerWorks[w.accountID] = [];
    followerWorks[w.accountID].push({
      id: w.workID,
      title: w.title,
      caption: w.caption || '',
      url: w.url || '',
      publishedAt: w.publishedAt,
      views: w.views ?? null,
      likes: w.likes ?? 0,
      comments: w.comments ?? 0,
      shares: w.shares ?? 0,
      collects: w.collects ?? 0,
      coverUrl: null,
      localCoverPath: null,
      authorName: w.authorDisplayName || '',
      authorAvatarUrl: null,
    });
  }
  for (const [k, list] of Object.entries(seedOverrides.followerWorks || {})) {
    followerWorks[k] = list;
  }

  const workGrowthHistory = {};
  for (const [workId, samples] of Object.entries(rev.growthHistory || {})) {
    const work = (rev.works || []).find((w) => w.workID === workId);
    const accId = work?.accountID || 'acc_bili_rev_01';
    if (!workGrowthHistory[accId]) workGrowthHistory[accId] = {};
    workGrowthHistory[accId][workId] = samples.map((s) => ({
      at: s.at,
      values: { views: s.views ?? 0, likes: s.likes ?? 0 },
    }));
  }

  const workReviews = {};
  for (const [workId, note] of Object.entries(rev.initialReviews || {})) {
    workReviews[workId] = {
      localVideoPath: note.localVideoPath ?? null,
      shortcomings: note.shortcomings || '',
      improvements: note.improvements || '',
      updatedAt: note.updatedAt || new Date().toISOString(),
      checklist: note.checklist || { step1Compare: 'done', step2Watch: 'done', step3Notes: 'done' },
    };
  }
  for (const [workId, note] of Object.entries(seedOverrides.workReviews || {})) {
    workReviews[workId] = {
      localVideoPath: note?.localVideoPath ?? null,
      shortcomings: note?.shortcomings || '',
      improvements: note?.improvements || '',
      updatedAt: note?.updatedAt || new Date().toISOString(),
      checklist: note?.checklist || { step1Compare: 'done', step2Watch: 'done', step3Notes: 'done' },
    };
  }

  const publishSchedules = (seedOverrides.publishSchedules || sched.schedules || []).map((s) => ({
    id: s.id,
    title: s.title,
    brand: s.brand,
    platforms: [...(s.platforms || [])],
    scheduledDay: s.scheduledDay,
    status: s.status === '已排期' ? 'planned' : (s.status || 'planned'),
    notes: s.notes || '',
    benchmarkVideoId: s.benchmarkVideoID ?? s.benchmarkVideoId ?? null,
    linkedWorkId: s.linkedWorkID ?? s.linkedWorkId ?? null,
    createdAt: s.createdAt || new Date().toISOString(),
    updatedAt: s.updatedAt || new Date().toISOString(),
  }));

  const normalizeBenchmarkAccount = (b, idx) => {
    const binding = String(b.binding || b.remoteId || b.id || `remote_${idx}`).trim();
    const name = String(b.name || b.displayName || binding || `对标博主_${idx}`).trim();
    return {
      id: b.id || `bench_acc_${idx}`,
      platform: b.platform || 'YouTube',
      binding,
      name,
      url: b.url || null,
      addedAt: b.addedAt || '2026-11-24T12:00:00Z',
    };
  };

  const blogger = bench.blogger;
  const benchmarkAccounts = seedOverrides.benchmarkAccounts
    ? seedOverrides.benchmarkAccounts.map(normalizeBenchmarkAccount)
    : (blogger
        ? [normalizeBenchmarkAccount({
            id: blogger.id,
            platform: blogger.platform,
            name: blogger.name,
            url: blogger.url,
            binding: blogger.binding,
            addedAt: '2026-11-24T12:00:00Z',
          }, 0)]
        : []);

  const benchmarkWorks = {};
  if (blogger?.works) {
    benchmarkWorks[blogger.id] = {
      works: blogger.works.map((w) => ({
        id: w.id,
        title: w.title,
        publishedAt: w.publishedAt,
        views: w.views,
        likes: w.likes,
        comments: 0,
        shares: 0,
        url: `${blogger.url}/${w.id}`,
      })),
      updatedAt: new Date().toISOString(),
    };
  }

  const normalizeBenchmarkVideo = (v, idx) => {
    const cid = v.canonicalId ?? v.canonicalID ?? null;
    const plat = v.platform || 'B站';
    return {
      id: v.id || `bvid_seed_${idx}`,
      platform: plat,
      sourceUrl: v.sourceUrl || (cid ? `https://www.bilibili.com/video/${cid}` : `https://example.com/video/${v.id || idx}`),
      canonicalId: cid,
      author: v.author ?? '测试对标频道',
      title: v.title ?? '效率工具爆款拆解样本',
      summaryText: v.summaryText ?? '',
      views: v.views ?? 10000,
      likes: v.likes ?? 500,
      comments: v.comments ?? 20,
      shares: v.shares ?? 10,
      collects: v.collects ?? 50,
      durationSeconds: v.durationSeconds ?? 60,
      localVideoFilename: v.localVideoFilename ?? null,
      coverFilename: v.coverFilename ?? null,
      playbackUrl: v.playbackUrl ?? null,
      coverUrl: v.coverUrl ?? null,
      fileSizeBytes: v.fileSizeBytes ?? null,
      downloadState: v.downloadState ?? 'pending',
      downloadError: v.downloadError ?? null,
      notes: v.notes ?? '',
      transcript: v.transcript ?? '',
      aiBreakdown: v.aiBreakdown ?? '',
      sourceBenchmarkAccountId: v.sourceBenchmarkAccountId ?? null,
      addedAt: v.addedAt || '2026-11-20T08:00:00Z',
      updatedAt: v.updatedAt || '2026-11-20T08:00:00Z',
    };
  };

  const benchmarkVideos = seedOverrides.benchmarkVideos
    ? seedOverrides.benchmarkVideos.map(normalizeBenchmarkVideo)
    : [
        {
          id: 'bvid_dc_01',
          platform: 'B站',
          sourceUrl: 'https://www.bilibili.com/video/BV1benchMock01',
          canonicalId: 'BV1benchMock01',
          author: '测试对标频道',
          title: '效率工具爆款拆解样本',
          summaryText: '前三秒抛出对比结论并展示实测效率。',
          views: 42000,
          likes: 2100,
          comments: 185,
          shares: 92,
          collects: 640,
          durationSeconds: 92,
          localVideoFilename: 'bvid_dc_01.mp4',
          coverFilename: null,
          playbackUrl: '/__e2e_media__/bvid_dc_01.mp4',
          coverUrl: null,
          fileSizeBytes: 1240000,
          downloadState: 'ready',
          downloadError: null,
          notes: '',
          transcript: '[00:00] 前 3 秒先亮出最终节省的 2 小时结果。[00:18] 对比旧流程三个卡点。[00:45] 总结一键模板。',
          aiBreakdown: '',
          sourceBenchmarkAccountId: blogger?.id || null,
          addedAt: '2026-11-20T08:00:00Z',
          updatedAt: '2026-11-20T08:00:00Z',
        },
      ];

  const commentsByWork = seedOverrides.commentsByWork || {
    BV1rev0001: {
      platform: 'B站',
      accountId: 'acc_bili_rev_01',
      workId: 'BV1rev0001',
      fetchedAt: '2026-11-25T10:00:00Z',
      total: 4,
      truncated: false,
      closed: false,
      comments: [
        { id: 'c1', author: '读者甲', text: '这个脚本模板怎么下载？节奏真清晰太实用了', likes: 24, ip: '北京', timeText: '1天前' },
        { id: 'c2', author: '读者乙', text: '为什么第一步运行会报错？请问支持 Mac 吗', likes: 18, ip: '上海', timeText: '1天前' },
        { id: 'c3', author: '读者丙', text: '干货满满，求下一期自动化表格', likes: 12, ip: '杭州', timeText: '2天前' },
        { id: 'c4', author: '读者丁', text: '比我之前手动整理快太多了，已收藏', likes: 9, ip: '深圳', timeText: '2天前' },
      ],
    },
  };

  const seed = {
    accounts,
    platformBindings,
    accountSnapshots: seedOverrides.accountSnapshots || [],
    followerWorks,
    workGrowthHistory,
    workReviews,
    publishSchedules,
    benchmarkAccounts,
    benchmarkWorks,
    benchmarkVideos,
    commentsByWork,
    monidKey: seedOverrides.monidKey !== undefined ? seedOverrides.monidKey : 'monid_live_mock_placeholder_0001',
    tikhubKey: seedOverrides.tikhubKey !== undefined ? seedOverrides.tikhubKey : '',
    aiKey: seedOverrides.aiConfigured === false ? '' : (seedOverrides.aiKey !== undefined ? seedOverrides.aiKey : 'sk-mock-placeholder-0001'),
    aiBaseUrl: '__MOCK_DEEPSEEK__',
    aiModel: 'deepseek-flash',
    dataSource: seedOverrides.dataSource || 'monid',
    faults: seedOverrides.faults || {},
  };

  if (typeof seedOverrides.transform === 'function') {
    seedOverrides.transform(seed);
  }
  return seed;
}

/**
 * Installs `window.__INCHWISE_MOCK_BRIDGE__` and `window.__INCHWISE_MOCK_SIDECAR__`
 * on the given Playwright `Page` BEFORE navigating (`page.addInitScript`).
 */
export async function installAppMockBridge(page, { seed = {}, baseUrls = {}, localStorage = null } = {}) {
  const resolvedSeed = {
    ...seed,
    aiBaseUrl:
      !seed.aiBaseUrl || seed.aiBaseUrl === '__MOCK_DEEPSEEK__'
        ? (baseUrls.deepseek || '')
        : seed.aiBaseUrl,
  };

  await page.route('**/__e2e_media__/**', async (route) => {
    const req = route.request();
    const fakeMp4 = Buffer.concat([
      Buffer.from([0x00, 0x00, 0x00, 0x18]),
      Buffer.from('ftypmp42', 'ascii'),
      Buffer.alloc(248, 0),
    ]);
    const range = req.headers().range;
    if (range) {
      const m = /bytes=(\d+)-(\d*)/.exec(range);
      const start = m ? Math.min(Number(m[1]), fakeMp4.length - 1) : 0;
      const end = m && m[2] ? Math.min(Number(m[2]), fakeMp4.length - 1) : fakeMp4.length - 1;
      const slice = fakeMp4.subarray(start, end + 1);
      return route.fulfill({
        status: 206,
        headers: {
          'content-type': 'video/mp4',
          'accept-ranges': 'bytes',
          'content-range': `bytes ${start}-${end}/${fakeMp4.length}`,
          'content-length': String(slice.length),
        },
        body: slice,
      });
    }
    return route.fulfill({
      status: 200,
      headers: {
        'content-type': 'video/mp4',
        'accept-ranges': 'bytes',
        'content-length': String(fakeMp4.length),
      },
      body: fakeMp4,
    });
  });

  await page.addInitScript(({ initialSeed, urls, lsEntries }) => {
    if (lsEntries && typeof window !== 'undefined' && window.localStorage) {
      for (const [k, v] of Object.entries(lsEntries)) {
        try { window.localStorage.setItem(k, String(v)); } catch { /* ignore */ }
      }
    }
    const clone = (v) => JSON.parse(JSON.stringify(v));
    const localCivilDateKey = (offsetDays = 0) => {
      const d = new Date();
      d.setHours(12, 0, 0, 0);
      d.setDate(d.getDate() + offsetDays);
      const y = d.getFullYear();
      const m = String(d.getMonth() + 1).padStart(2, '0');
      const day = String(d.getDate()).padStart(2, '0');
      return `${y}-${m}-${day}`;
    };
    const listeners = new Map();
    const emit = (ev, payload) => {
      const set = listeners.get(ev);
      if (!set) return;
      for (const fn of set) {
        try { fn(payload); } catch { /* ignore listener errors */ }
      }
    };

    const normalizePlatform = (raw) => {
      const low = String(raw || '').trim().toLowerCase();
      if (low === 'bilibili' || low === 'b站') return 'B站';
      if (low === 'xiaohongshu' || low === '小红书') return '小红书';
      if (low === 'douyin' || low === '抖音') return '抖音';
      if (low === 'wechatchannels' || low === 'wechat_channels' || low === '视频号') return '视频号';
      if (low === 'youtube') return 'YouTube';
      if (low === 'tiktok') return 'TikTok';
      if (low === 'x') return 'X';
      if (low === 'instagram') return 'Instagram';
      return String(raw || '').trim();
    };

    const parseCnNumber = (raw) => {
      const s = String(raw ?? '').trim().replace(/[,，\s]/g, '');
      if (!s) throw new Error('数值不能为空');
      const m = s.match(/^(-?\d+(?:\.\d+)?)([万w千k亿])?$/i);
      if (!m) throw new Error(`无效数字格式: ${raw}`);
      const num = Number(m[1]);
      if (!Number.isFinite(num) || num < 0) throw new Error('数值不能为负数');
      const unit = (m[2] || '').toLowerCase();
      if (!unit && s.includes('.')) throw new Error('纯小数需带单位（如 1.2万）');
      const mul = unit === '万' || unit === 'w' ? 10000 : unit === '千' || unit === 'k' ? 1000 : unit === '亿' ? 100000000 : 1;
      const out = Math.round(num * mul);
      if (out > 1000000000000) throw new Error('超出最大数值上限 1000000000000');
      return out;
    };

    const normalizeCivilDate = (raw) => {
      const s = String(raw ?? '').trim().replace(/\//g, '-');
      if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) throw new Error(`无效日期格式: ${raw}`);
      return s;
    };

    const maskKey = (k) => (!k ? null : k.length <= 8 ? '****' : `${k.slice(0, 6)}...${k.slice(-4)}`);

    const state = {
      revision: 1,
      accounts: clone(initialSeed.accounts || []),
      platformBindings: clone(initialSeed.platformBindings || {}),
      accountSnapshots: clone(initialSeed.accountSnapshots || []),
      accountCsvMappings: clone(initialSeed.accountCsvMappings || []),
      followerWorks: clone(initialSeed.followerWorks || {}),
      followerWorksLists: clone(initialSeed.followerWorksLists || {}),
      workGrowthHistory: clone(initialSeed.workGrowthHistory || {}),
      workReviews: clone(initialSeed.workReviews || {}),
      benchmarkAccounts: clone(initialSeed.benchmarkAccounts || []),
      benchmarkSnapshots: clone(initialSeed.benchmarkSnapshots || {}),
      benchmarkWorks: clone(initialSeed.benchmarkWorks || {}),
      benchmarkVideos: clone(initialSeed.benchmarkVideos || []),
      publishSchedules: clone(initialSeed.publishSchedules || []),
      commentsByWork: clone(initialSeed.commentsByWork || {}),
      backups: clone(initialSeed.backups || []),
      agentInboxQueue: clone(initialSeed.agentInboxQueue || null),
      deletedUndoStack: new Map(),
      cachedMedia: new Map(),
      monidKey: initialSeed.monidKey ?? '',
      tikhubKey: initialSeed.tikhubKey ?? '',
      aiKey: initialSeed.aiKey ?? '',
      aiBaseUrl: initialSeed.aiBaseUrl || '',
      aiModel: initialSeed.aiModel || 'deepseek-flash',
      dataSource: initialSeed.dataSource || 'auto',
      tikhubUsedCount: Number(initialSeed.tikhubUsedCount || 0),
      scheduler: {
        enabled: true,
        minuteOfDay: 540,
        timeText: '09:00',
        includeWorks: true,
        includeBenchmarks: true,
        isIsolatedRoot: true,
        isRunning: false,
        scheduleHint: '每日 09:00 自动刷新',
        statusText: '已就绪',
        todayRecord: null,
      },
      localEnvTools: initialSeed.localEnvTools || [
        { id: 'yt-dlp', name: 'yt-dlp', status: 'missing', path: null, version: null, requirement: '>= 2024.01', hint: '用于下载对标视频', installCommand: 'brew install yt-dlp', packageManager: 'Homebrew' },
        { id: 'ffmpeg', name: 'ffmpeg', status: 'ready', path: '/opt/homebrew/bin/ffmpeg', version: '7.1', requirement: '>= 6.0', hint: '音视频转码与切片', installCommand: 'brew install ffmpeg', packageManager: 'Homebrew' },
        { id: 'node', name: 'Node.js', status: 'ready', path: '/usr/local/bin/node', version: '22.14.0', requirement: '>= 22.5', hint: '浏览器采集辅助运行时', installCommand: 'brew install node', packageManager: 'Homebrew' },
        { id: 'chrome', name: 'Google Chrome', status: 'ready', path: '/Applications/Google Chrome.app', version: '132', requirement: 'CDP', hint: '登录态采集浏览器', installCommand: 'brew install --cask google-chrome', packageManager: 'Homebrew' },
      ],
      slowRefreshDelayMs: Number(initialSeed.slowRefreshDelayMs || 0),
    };

    const buildCredStatus = () => ({
      monid: { configured: Boolean(state.monidKey), source: state.monidKey ? 'localFile' : 'unconfigured', maskedPreview: maskKey(state.monidKey) },
      tikhub: { configured: Boolean(state.tikhubKey), source: state.tikhubKey ? 'localFile' : 'unconfigured', maskedPreview: maskKey(state.tikhubKey) },
      ai: {
        configured: Boolean(state.aiKey),
        source: state.aiKey ? 'localFile' : 'unconfigured',
        maskedPreview: maskKey(state.aiKey),
        baseUrl: state.aiBaseUrl,
        baseUrlFromEnv: false,
        model: state.aiModel,
        modelFromEnv: false,
      },
      dataSource: state.dataSource,
      dataSourceFromEnv: false,
      canPersist: true,
      isIsolatedRoot: true,
      usesKeychain: false,
    });

    const civilDayToEpochDays = (dayStr) => {
      const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(dayStr || '').trim());
      if (!m) return null;
      return Math.floor(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])) / 86400000);
    };

    const isoToLocalCivilDay = (isoStr) => {
      if (!isoStr) return '';
      const d = new Date(isoStr);
      if (Number.isNaN(d.getTime())) return String(isoStr).slice(0, 10);
      const y = d.getFullYear();
      const m = String(d.getMonth() + 1).padStart(2, '0');
      const day = String(d.getDate()).padStart(2, '0');
      return `${y}-${m}-${day}`;
    };

    const buildReconciledSchedules = () => {
      const accountById = new Map(state.accounts.map((a) => [a.id, a]));
      const publishedWorks = [];
      for (const [accId, works] of Object.entries(state.followerWorks || {})) {
        const acc = accountById.get(accId);
        if (!acc) continue;
        const platform = normalizePlatform(acc.platform);
        for (const w of works || []) {
          const day = isoToLocalCivilDay(w.publishedAt);
          if (!day) continue;
          publishedWorks.push({
            day,
            work: {
              id: w.id,
              workId: w.id,
              accountId: acc.id,
              brand: acc.brand,
              platform,
              title: w.title,
              caption: w.caption || '',
              url: w.url || '',
              publishedAt: w.publishedAt,
              views: w.views ?? null,
              likes: w.likes ?? 0,
              comments: w.comments ?? 0,
              shares: w.shares ?? 0,
              collects: w.collects ?? 0,
            },
          });
        }
      }

      const candidates = [];
      for (const sched of state.publishSchedules || []) {
        const schedEpoch = civilDayToEpochDays(sched.scheduledDay);
        const schedTitle = String(sched.title || '').trim().toLowerCase();
        for (const rawPlat of sched.platforms || []) {
          const platform = normalizePlatform(rawPlat);
          for (const pw of publishedWorks) {
            if (pw.work.brand !== sched.brand || pw.work.platform !== platform) continue;
            const explicitLink = Boolean(sched.linkedWorkId)
              && (sched.linkedWorkId === pw.work.id || sched.linkedWorkId === pw.work.workId);
            const workEpoch = civilDayToEpochDays(pw.day);
            const dayDist = schedEpoch !== null && workEpoch !== null
              ? Math.abs(workEpoch - schedEpoch)
              : 999;
            if (!explicitLink && dayDist > 1) continue;
            const workTitle = String(pw.work.title || '').trim().toLowerCase();
            const exactTitle = schedTitle.length > 0 && schedTitle === workTitle;
            const substrTitle = schedTitle.length > 0
              && (workTitle.includes(schedTitle) || schedTitle.includes(workTitle));
            const score = (explicitLink ? 10 : 0)
              + (exactTitle ? 3 : substrTitle ? 2 : 0)
              + (dayDist === 0 ? 1 : 0);
            candidates.push({
              scheduleId: sched.id,
              scheduleDay: sched.scheduledDay,
              platform,
              work: pw.work,
              score,
              dayDist,
            });
          }
        }
      }

      candidates.sort(
        (a, b) => b.score - a.score
          || a.dayDist - b.dayDist
          || a.scheduleDay.localeCompare(b.scheduleDay)
          || a.scheduleId.localeCompare(b.scheduleId)
          || a.work.id.localeCompare(b.work.id),
      );

      const matchedSlotKeys = new Set();
      const matchedWorkKeys = new Set();
      const reconciled = {};
      for (const cand of candidates) {
        const slotKey = `${cand.scheduleId}::${cand.platform}`;
        const workKey = `${cand.work.accountId}::${cand.work.id}`;
        if (matchedSlotKeys.has(slotKey) || matchedWorkKeys.has(workKey)) continue;
        matchedSlotKeys.add(slotKey);
        matchedWorkKeys.add(workKey);
        if (!reconciled[cand.scheduleId]) reconciled[cand.scheduleId] = {};
        reconciled[cand.scheduleId][cand.platform] = clone(cand.work);
      }

      const calendarEntries = [];
      for (const sched of state.publishSchedules || []) {
        for (const rawPlat of sched.platforms || []) {
          const platform = normalizePlatform(rawPlat);
          const slotKey = `${sched.id}::${platform}`;
          if (matchedSlotKeys.has(slotKey)) continue;
          calendarEntries.push({
            day: sched.scheduledDay,
            accountId: null,
            brand: sched.brand,
            platform,
            title: sched.title,
            state: 'scheduled',
            scheduleId: sched.id,
          });
        }
      }

      return { reconciled, calendarEntries };
    };

    const buildSnapshot = () => ({
      startupStatus: { ready: true, startupError: null },
      revision: state.revision,
      stateHash: `mock_hash_${state.revision}`,
      updatedAt: new Date().toISOString(),
      stateId: 'e2e_app_state',
      lastPersistWarning: null,
      statusMessage: '已连接隔离测试工作区',
      safeDataDir: '/tmp/inchwise-e2e-isolated',
      isIsolatedRoot: true,
      accounts: clone(state.accounts),
      platformBindings: clone(state.platformBindings),
      accountSnapshots: clone(state.accountSnapshots),
      accountCsvMappings: clone(state.accountCsvMappings),
      followerWorks: clone(state.followerWorks),
      followerWorksLists: clone(state.followerWorksLists),
      workGrowthHistory: clone(state.workGrowthHistory),
      workReviews: clone(state.workReviews),
      benchmarkAccounts: clone(state.benchmarkAccounts),
      benchmarkSnapshots: clone(state.benchmarkSnapshots),
      benchmarkWorks: clone(state.benchmarkWorks),
      benchmarkVideos: clone(state.benchmarkVideos),
      publishSchedules: clone(state.publishSchedules),
      reconciledSchedules: buildReconciledSchedules(),
      credentialsStatus: buildCredStatus(),
      schedulerStatus: clone(state.scheduler),
    });

    const bump = (reason) => {
      state.revision += 1;
      emit('workspace://state-updated', { reason, revision: state.revision });
    };

    const formatAuditNote = (snap) => {
      const parsed = snap.capturedAt ? new Date(snap.capturedAt) : null;
      const timeLabel = parsed && !Number.isNaN(parsed.getTime())
        ? `${String(parsed.getMonth() + 1).padStart(2, '0')}-${String(parsed.getDate()).padStart(2, '0')} ${String(parsed.getHours()).padStart(2, '0')}:${String(parsed.getMinutes()).padStart(2, '0')}`
        : String(snap.date || '');
      const parts = [`粉丝=${snap.followers}`];
      if (snap.views !== null && snap.views !== undefined) parts.push(`播放=${snap.views}`);
      if (snap.likes !== null && snap.likes !== undefined) parts.push(`获赞=${snap.likes}`);
      if (snap.works !== null && snap.works !== undefined) parts.push(`作品=${snap.works}`);
      parts.push(`来源=${snap.source}`);
      return `覆盖前(${timeLabel}): ${parts.join(', ')}`;
    };

    const validateOptionalHttpUrl = (raw) => {
      const trimmed = String(raw || '').trim();
      if (!trimmed) return '';
      if (!/^https?:\/\//i.test(trimmed)) {
        throw new Error('主页链接仅支持 http:// 或 https:// 协议。');
      }
      let parsed;
      try {
        parsed = new URL(trimmed);
      } catch {
        throw new Error('主页链接格式无效，仅支持有效的 http:// 或 https:// 地址。');
      }
      if ((parsed.protocol !== 'http:' && parsed.protocol !== 'https:') || !parsed.hostname) {
        throw new Error('主页链接必须包含有效的 http:// 或 https:// 主机名。');
      }
      return trimmed;
    };

    const parseCsvLines = (csvText) => {
      const lines = String(csvText || '').split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
      if (lines.length === 0) return { headers: [], rows: [] };
      const headers = lines[0].split(',').map((c) => c.trim());
      const rows = lines.slice(1).map((line) => line.split(',').map((c) => c.trim()));
      return { headers, rows };
    };

    const analyzeComments = (comments) => {
      const praiseWords = ['清晰', '实用', '干货', '太', '喜欢', '收藏', '棒'];
      const complaintWords = ['报错', '慢', '卡', '模糊', '失望'];
      let praise = 0;
      let complaints = 0;
      const questions = [];
      const kwCounts = new Map();
      for (const c of comments || []) {
        const text = String(c.text || '');
        if (text.includes('？') || text.includes('?') || text.includes('怎么') || text.includes('为什么')) {
          questions.push({ text, likes: c.likes || 0 });
        }
        if (praiseWords.some((w) => text.includes(w))) praise += 1;
        if (complaintWords.some((w) => text.includes(w))) complaints += 1;
        for (const token of ['模板', '脚本', '节奏', 'Mac', '自动化', '效率']) {
          if (text.includes(token)) kwCounts.set(token, (kwCounts.get(token) || 0) + 1);
        }
      }
      const keywords = [...kwCounts.entries()].map(([word, count]) => ({ word, count }));
      return {
        total: (comments || []).length,
        questions,
        questionCount: questions.length,
        keywords,
        praise,
        complaints,
        summary: `共分析 ${(comments || []).length} 条评论，提炼 ${questions.length} 个高频问题`,
      };
    };

    const API_SUPPORTED_PLATFORMS = new Set(['B站', '小红书', '抖音', '视频号', 'YouTube', 'TikTok']);

    const normalizeGatewayKey = (raw) => String(raw || '').trim().replace(/^Bearer\s+/i, '').trim();

    const redactSecretFromMessage = (msg, extraKeys = []) => {
      let out = String(msg || '');
      const secrets = [state.monidKey, state.tikhubKey, state.aiKey, ...extraKeys]
        .map((s) => normalizeGatewayKey(s))
        .filter((s) => s.length >= 6);
      for (const sec of secrets) {
        out = out.split(sec).join('[REDACTED]');
      }
      return out;
    };

    const makeGatewayError = (message, { status = null, safeToFallback = false, notFound = false, ambiguousCharge = false } = {}) => {
      const err = new Error(redactSecretFromMessage(message));
      err.status = status;
      err.safeToFallback = safeToFallback;
      err.notFound = notFound;
      err.ambiguousCharge = ambiguousCharge;
      return err;
    };

    const parseCompactHumanCount = (raw) => {
      if (typeof raw === 'number' && Number.isFinite(raw)) return Math.round(raw);
      const s = String(raw || '').trim();
      if (!s) return null;
      const m = s.match(/([0-9]+(?:\.[0-9]+)?)\s*(万|w|千|k|m|亿)?/i);
      if (!m) return null;
      const val = Number(m[1]);
      if (!Number.isFinite(val)) return null;
      const unit = (m[2] || '').toLowerCase();
      const mul = unit === '万' || unit === 'w'
        ? 10000
        : unit === '千' || unit === 'k'
          ? 1000
          : unit === 'm'
            ? 1000000
            : unit === '亿'
              ? 100000000
              : 1;
      return Math.round(val * mul);
    };

    const resolveAiBaseUrl = (overrideBaseUrl = '') => {
      const raw = String(overrideBaseUrl || state.aiBaseUrl || '').trim().replace(/\/+$/, '');
      if (raw && raw !== '__MOCK_DEEPSEEK__' && /^https?:\/\/(127\.0\.0\.1|localhost)(:\d+)?(\/.*)?$/i.test(raw)) {
        return raw;
      }
      if (urls.deepseek) {
        return String(urls.deepseek).trim().replace(/\/+$/, '');
      }
      return '';
    };

    const buildTikHubUsage = () => {
      const used = state.tikhubUsedCount;
      const limit = 5000;
      const estimatedUsd = Number((used * 0.01).toFixed(2));
      return {
        used,
        limit,
        estimatedUsd,
        budgetText: `${used} / 5,000 次（预估 $${estimatedUsd.toFixed(2)}）`,
      };
    };

    const buildMinimalWavBytes = () => {
      const buf = new Uint8Array(44);
      const writeAscii = (offset, str) => {
        for (let i = 0; i < str.length; i += 1) buf[offset + i] = str.charCodeAt(i);
      };
      const view = new DataView(buf.buffer);
      writeAscii(0, 'RIFF');
      view.setUint32(4, 36, true);
      writeAscii(8, 'WAVE');
      writeAscii(12, 'fmt ');
      view.setUint32(16, 16, true);
      view.setUint16(20, 1, true);
      view.setUint16(22, 1, true);
      view.setUint32(24, 16000, true);
      view.setUint32(28, 32000, true);
      view.setUint16(32, 2, true);
      view.setUint16(34, 16, true);
      writeAscii(36, 'data');
      view.setUint32(40, 0, true);
      return buf;
    };

    const readJsonOrTextError = async (res) => {
      const txt = await res.text().catch(() => '');
      try {
        const j = JSON.parse(txt);
        return j?.error?.message || j?.message || txt || res.statusText || 'Unknown error';
      } catch {
        return txt || res.statusText || 'Unknown error';
      }
    };

    const runMonidEndpoint = async (endpoint, input = {}) => {
      const key = normalizeGatewayKey(state.monidKey);
      if (!key) {
        throw makeGatewayError('请先在服务设置中配置 Monid API 密钥。', { safeToFallback: true });
      }
      if (!urls.monid) {
        throw makeGatewayError('未配置 Monid 服务地址', { safeToFallback: true });
      }
      let initRes;
      try {
        initRes = await fetch(`${urls.monid}/v1/run`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${key}`,
          },
          body: JSON.stringify({ endpoint, input }),
        });
      } catch (err) {
        throw makeGatewayError(`Monid 网络请求失败: ${err?.message || err}`, { safeToFallback: true });
      }
      if (initRes.status !== 202 && !initRes.ok) {
        const msg = await readJsonOrTextError(initRes);
        const safe = [401, 402, 403, 404, 429].includes(initRes.status) || initRes.status >= 500;
        throw makeGatewayError(`Monid POST /v1/run HTTP ${initRes.status}: ${msg}`, {
          status: initRes.status,
          safeToFallback: safe,
        });
      }
      const initJson = await initRes.json();
      const runId = initJson?.runId;
      if (!runId) {
        throw makeGatewayError('Monid /v1/run 响应缺少 runId', { safeToFallback: false });
      }

      for (let attempt = 0; attempt < 25; attempt += 1) {
        if (attempt > 0) await new Promise((r) => setTimeout(r, 25));
        const pollRes = await fetch(`${urls.monid}/v1/runs/${encodeURIComponent(runId)}`, {
          headers: { Authorization: `Bearer ${key}` },
        });
        if (!pollRes.ok) {
          const msg = await readJsonOrTextError(pollRes);
          throw makeGatewayError(`Monid GET /v1/runs/${runId} HTTP ${pollRes.status}: ${msg}`, {
            status: pollRes.status,
            safeToFallback: false,
            ambiguousCharge: true,
          });
        }
        const pollJson = await pollRes.json();
        const st = String(pollJson?.status || '').toUpperCase();
        if (st === 'RUNNING' || st === 'PENDING' || st === 'QUEUED') continue;

        const costUsd = Number(pollJson?.cost?.value ?? 0);
        if (st !== 'COMPLETED') {
          const safe = costUsd <= 0 && (st === 'FAILED' || st === 'TIMED_OUT');
          throw makeGatewayError(`Monid 任务状态异常: ${st}`, { safeToFallback: safe });
        }
        const providerHttp = Number(pollJson?.providerResponse?.httpStatus ?? 200);
        if (providerHttp >= 400 || pollJson?.output === null || pollJson?.output === undefined) {
          const safe = costUsd <= 0 && (providerHttp === 408 || (providerHttp >= 500 && providerHttp < 600));
          const pErr = pollJson?.providerResponse?.error || `HTTP ${providerHttp}`;
          throw makeGatewayError(`Monid 上游接口异常 HTTP ${providerHttp}: ${pErr}`, {
            status: providerHttp,
            safeToFallback: safe,
          });
        }
        const out = pollJson.output;
        if (out && typeof out === 'object' && Object.prototype.hasOwnProperty.call(out, 'code') && Object.prototype.hasOwnProperty.call(out, 'data')) {
          if (out.code !== 200) {
            throw makeGatewayError(`Monid 解包业务码异常 code=${out.code}: ${out.message || ''}`, { safeToFallback: false });
          }
          return out.data;
        }
        return out;
      }

      throw makeGatewayError(`Monid 任务轮询超时 (${runId})，禁止自动重试`, {
        safeToFallback: false,
        ambiguousCharge: true,
      });
    };

    const runTikHubEndpoint = async (endpoint, method = 'GET', queryParams = {}, body = null) => {
      const key = normalizeGatewayKey(state.tikhubKey);
      if (!key) {
        throw makeGatewayError('请先在服务设置中配置 TikHub API 密钥。');
      }
      if (!urls.tikhub) {
        throw makeGatewayError('未配置 TikHub 服务地址');
      }
      const u = new URL(`${urls.tikhub}${endpoint}`);
      for (const [k, v] of Object.entries(queryParams || {})) {
        if (v !== undefined && v !== null && v !== '') u.searchParams.set(k, String(v));
      }
      const reqOpts = {
        method,
        headers: {
          Authorization: `Bearer ${key}`,
          ...(method === 'POST' ? { 'Content-Type': 'application/json' } : {}),
        },
        ...(method === 'POST' ? { body: JSON.stringify(body || {}) } : {}),
      };
      state.tikhubUsedCount += 1;
      const res = await fetch(u.toString(), reqOpts);
      if (!res.ok) {
        const msg = await readJsonOrTextError(res);
        throw makeGatewayError(`TikHub HTTP ${res.status}: ${msg}`, { status: res.status });
      }
      const json = await res.json();
      if (json && typeof json === 'object' && json.code !== undefined && json.code !== 200) {
        throw makeGatewayError(`TikHub 业务码异常 code=${json.code}: ${json.message || ''}`, { status: Number(json.code) || null });
      }
      return json && typeof json === 'object' && Object.prototype.hasOwnProperty.call(json, 'data') ? json.data : json;
    };

    const invokeGatewayRoute = async ({ endpoint, method = 'GET', queryParams = {}, body = {} }) => {
      const pref = state.dataSource || 'auto';
      const monidInput = {
        ...(Object.keys(queryParams || {}).length > 0 ? { queryParams } : {}),
        ...(method === 'POST' && body ? { body } : {}),
      };
      const hasMonid = Boolean(normalizeGatewayKey(state.monidKey) && urls.monid);
      const hasTikHub = Boolean(normalizeGatewayKey(state.tikhubKey) && urls.tikhub);

      if (pref === 'monid') {
        const data = await runMonidEndpoint(endpoint, monidInput);
        return { data, source: 'monid' };
      }
      if (pref === 'tikHub') {
        const data = await runTikHubEndpoint(endpoint, method, queryParams, body);
        return { data, source: 'tikHub' };
      }
      if (hasMonid) {
        try {
          const data = await runMonidEndpoint(endpoint, monidInput);
          return { data, source: 'monid' };
        } catch (err) {
          if (err?.safeToFallback && hasTikHub) {
            const data = await runTikHubEndpoint(endpoint, method, queryParams, body);
            return { data, source: 'tikHub' };
          }
          throw err;
        }
      }
      if (hasTikHub) {
        const data = await runTikHubEndpoint(endpoint, method, queryParams, body);
        return { data, source: 'tikHub' };
      }
      throw makeGatewayError('请先在服务设置中配置 Monid 或 TikHub API 密钥。');
    };

    const searchPlatformCandidates = async (rawPlatform, rawQuery) => {
      const platform = normalizePlatform(rawPlatform);
      if (!API_SUPPORTED_PLATFORMS.has(platform)) {
        throw new Error(`${platform || rawPlatform || '该平台'} 暂不支持数据网关查询，请使用浏览器助手或手工录入。`);
      }
      const query = String(rawQuery || '').trim();
      if (!query) throw new Error('请输入搜索关键词或账号 ID');

      if (platform === 'B站') {
        const { data } = await invokeGatewayRoute({
          endpoint: '/api/v1/bilibili/app/fetch_search_by_type',
          method: 'GET',
          queryParams: { keyword: query, search_type: 'bili_user', page: '1' },
        });
        return (data?.items || []).map((u) => ({
          id: String(u.mid),
          name: u.uname || String(u.mid),
          handle: String(u.mid),
          avatarUrl: u.upic || null,
          followers: u.fans !== undefined && u.fans !== null ? Number(u.fans) : null,
          profileUrl: `https://space.bilibili.com/${u.mid}`,
        }));
      }
      if (platform === '小红书') {
        const { data } = await invokeGatewayRoute({
          endpoint: '/api/v1/xiaohongshu/app_v2/search_users',
          method: 'GET',
          queryParams: { keyword: query, page: '1' },
        });
        return (data?.users || []).map((u) => ({
          id: String(u.user_id),
          name: u.nickname || String(u.user_id),
          handle: u.red_id || String(u.user_id),
          avatarUrl: u.imageb || null,
          followers: u.fans !== undefined && u.fans !== null ? Number(u.fans) : null,
          profileUrl: `https://www.xiaohongshu.com/user/profile/${u.user_id}`,
        }));
      }
      if (platform === '抖音') {
        if (query === 'missing_user') {
          const { data } = await invokeGatewayRoute({
            endpoint: '/api/v1/douyin/web/handler_user_profile_v2',
            method: 'GET',
            queryParams: { unique_id: query },
          });
          if (data?.status_code === 10202 || !data?.user) return [];
          const u = data.user;
          return [{
            id: String(u.sec_uid || u.unique_id),
            name: u.nickname || query,
            handle: u.unique_id || u.sec_uid,
            avatarUrl: u.avatar_thumb?.url_list?.[0] || null,
            followers: u.follower_count ?? null,
            profileUrl: `https://www.douyin.com/user/${u.sec_uid || ''}`,
          }];
        }
        const { data } = await invokeGatewayRoute({
          endpoint: '/api/v1/douyin/search/fetch_user_search_v2',
          method: 'POST',
          body: { keyword: query },
        });
        return (data?.user_list || []).map((entry) => {
          const u = entry?.user_info || {};
          return {
            id: String(u.sec_uid || u.unique_id || ''),
            name: u.nickname || u.unique_id || '',
            handle: u.unique_id || u.sec_uid || '',
            avatarUrl: u.avatar_thumb?.url_list?.[0] || null,
            followers: u.follower_count ?? null,
            profileUrl: `https://www.douyin.com/user/${u.sec_uid || ''}`,
          };
        }).filter((c) => c.id);
      }
      if (platform === '视频号') {
        const { data } = await invokeGatewayRoute({
          endpoint: '/api/v1/wechat_search/v2/fetch_search',
          method: 'POST',
          body: { query },
        });
        return (data?.accounts || [])
          .filter((a) => String(a.username || '').startsWith('v2_') && String(a.username || '').endsWith('@finder'))
          .map((a) => ({
            id: String(a.username),
            name: a.nickname || String(a.username),
            handle: String(a.username),
            avatarUrl: a.head_url || null,
            followers: a.fans_count !== undefined && a.fans_count !== null ? Number(a.fans_count) : null,
            profileUrl: null,
          }));
      }
      if (platform === 'YouTube') {
        const { data } = await invokeGatewayRoute({
          endpoint: '/api/v1/youtube/web_v2/search_channels',
          method: 'GET',
          queryParams: { query },
        });
        return (data?.channels || []).map((c) => ({
          id: String(c.channel_id),
          name: c.title || String(c.channel_id),
          handle: c.handle || String(c.channel_id),
          avatarUrl: c.thumbnails?.[0]?.url || null,
          followers: parseCompactHumanCount(c.subscriber_count),
          profileUrl: `https://www.youtube.com/channel/${c.channel_id}`,
        }));
      }
      // TikTok
      if (query === 'missing_user') {
        const { data } = await invokeGatewayRoute({
          endpoint: '/api/v1/tiktok/web/fetch_user_profile',
          method: 'GET',
          queryParams: { uniqueId: query },
        });
        if (data?.statusCode === 10202 || !data?.userInfo?.user) return [];
      }
      const { data } = await invokeGatewayRoute({
        endpoint: '/api/v1/tiktok/app/v3/fetch_user_search_result',
        method: 'GET',
        queryParams: { keyword: query },
      });
      return (data?.user_list || []).map((entry) => {
        const u = entry?.user_info || {};
        return {
          id: String(u.sec_uid || u.unique_id || ''),
          name: u.nickname || u.unique_id || '',
          handle: u.unique_id || u.sec_uid || '',
          avatarUrl: u.avatar_thumb?.url_list?.[0] || null,
          followers: u.follower_count ?? null,
          profileUrl: u.unique_id ? `https://www.tiktok.com/@${u.unique_id}` : null,
        };
      }).filter((c) => c.id);
    };

    const fetchPlatformProfileAndWorks = async (rawPlatform, bindingId, includeWorks = true) => {
      const platform = normalizePlatform(rawPlatform);
      if (!API_SUPPORTED_PLATFORMS.has(platform)) {
        throw new Error(`平台「${rawPlatform}」暂不支持数据网关采集。`);
      }
      const fetchedAt = new Date().toISOString();
      let followers = null;
      let warning = null;
      let usedSource = 'monid';
      const works = [];

      if (platform === 'B站') {
        const prof = await invokeGatewayRoute({
          endpoint: '/api/v1/bilibili/web/fetch_user_relation_stat',
          method: 'GET',
          queryParams: { vmid: bindingId },
        });
        usedSource = prof.source;
        followers = prof.data?.follower !== undefined ? Number(prof.data.follower) : null;
        if (includeWorks) {
          const wRes = await invokeGatewayRoute({
            endpoint: '/api/v1/bilibili/web/fetch_user_post_videos',
            method: 'GET',
            queryParams: { host_mid: bindingId, pn: '1', ps: '20' },
          });
          for (const w of wRes.data?.list?.vlist || []) {
            works.push({
              id: String(w.bvid),
              title: w.title || '',
              url: `https://www.bilibili.com/video/${w.bvid}`,
              publishedAt: w.created ? new Date(Number(w.created) * 1000).toISOString() : fetchedAt,
              fetchedAt,
              views: w.play ?? null,
              likes: null,
              comments: null,
              shares: null,
              collects: null,
              previousValues: null,
              pageIndex: 0,
              coverUrl: w.pic || null,
            });
          }
        }
      } else if (platform === '小红书') {
        const prof = await invokeGatewayRoute({
          endpoint: '/api/v1/xiaohongshu/app_v2/get_user_info',
          method: 'GET',
          queryParams: { user_id: bindingId },
        });
        usedSource = prof.source;
        followers = prof.data?.fans !== undefined ? Number(prof.data.fans) : null;
        if (includeWorks) {
          const wRes = await invokeGatewayRoute({
            endpoint: '/api/v1/xiaohongshu/app_v2/get_user_posted_notes',
            method: 'GET',
            queryParams: { user_id: bindingId },
          });
          for (const n of wRes.data?.notes || []) {
            works.push({
              id: String(n.note_id),
              title: n.display_title || '',
              url: `https://www.xiaohongshu.com/explore/${n.note_id}`,
              publishedAt: n.time ? new Date(Number(n.time) * 1000).toISOString() : fetchedAt,
              fetchedAt,
              views: null,
              likes: n.interact_info?.liked_count !== undefined ? Number(n.interact_info.liked_count) : null,
              comments: n.interact_info?.comments_count !== undefined ? Number(n.interact_info.comments_count) : null,
              shares: n.interact_info?.shared_count !== undefined ? Number(n.interact_info.shared_count) : null,
              collects: n.interact_info?.collected_count !== undefined ? Number(n.interact_info.collected_count) : null,
              previousValues: null,
              pageIndex: 0,
              coverUrl: n.cover?.url || null,
            });
          }
        }
      } else if (platform === '抖音') {
        const prof = await invokeGatewayRoute({
          endpoint: '/api/v1/douyin/web/handler_user_profile',
          method: 'GET',
          queryParams: { sec_user_id: bindingId },
        });
        usedSource = prof.source;
        followers = prof.data?.user?.follower_count !== undefined ? Number(prof.data.user.follower_count) : null;
        if (includeWorks) {
          const wRes = await invokeGatewayRoute({
            endpoint: '/api/v1/douyin/web/fetch_user_post_videos',
            method: 'GET',
            queryParams: { sec_user_id: bindingId, max_cursor: '0', count: '20' },
          });
          for (const a of wRes.data?.aweme_list || []) {
            works.push({
              id: String(a.aweme_id),
              title: a.desc || '',
              url: `https://www.douyin.com/video/${a.aweme_id}`,
              publishedAt: a.create_time ? new Date(Number(a.create_time) * 1000).toISOString() : fetchedAt,
              fetchedAt,
              views: a.statistics?.play_count ?? null,
              likes: a.statistics?.digg_count ?? null,
              comments: a.statistics?.comment_count ?? null,
              shares: a.statistics?.share_count ?? null,
              collects: a.statistics?.collect_count ?? null,
              previousValues: null,
              pageIndex: 0,
              coverUrl: a.video?.cover?.url_list?.[0] || a.video?.origin_cover?.url_list?.[0] || null,
            });
          }
        }
      } else if (platform === '视频号') {
        const prof = await invokeGatewayRoute({
          endpoint: '/api/v1/wechat_channels/v2/fetch_user_profile',
          method: 'POST',
          body: { username: bindingId },
        });
        usedSource = prof.source;
        const fansCount = prof.data?.contact?.fans_count;
        if (fansCount === 0) {
          followers = null;
          warning = '视频号返回 0 粉占位，已跳过更新粉丝数';
        } else if (fansCount !== undefined && fansCount !== null) {
          followers = Number(fansCount);
        }
        if (includeWorks) {
          const wRes = await invokeGatewayRoute({
            endpoint: '/api/v1/wechat_channels/v2/fetch_user_videos',
            method: 'POST',
            body: { username: bindingId },
          });
          for (const obj of wRes.data?.object || []) {
            const m = obj?.objectDesc?.media?.[0] || {};
            let coverUrl = null;
            if (m.cover_url && !String(m.cover_url).includes('wxapp.tc.qq.com/251/20302/')) {
              coverUrl = m.cover_url_token ? `${m.cover_url}&token=${encodeURIComponent(m.cover_url_token)}` : m.cover_url;
            } else if (m.thumb_url && !String(m.thumb_url).includes('wxapp.tc.qq.com/251/20302/')) {
              coverUrl = m.thumb_url_token ? `${m.thumb_url}&token=${encodeURIComponent(m.thumb_url_token)}` : m.thumb_url;
            }
            works.push({
              id: String(obj.id),
              title: obj.objectDesc?.description || '',
              url: null,
              publishedAt: obj.create_time ? new Date(Number(obj.create_time) * 1000).toISOString() : fetchedAt,
              fetchedAt,
              views: obj.read_count ?? null,
              likes: obj.like_count ?? null,
              comments: obj.comment_count ?? null,
              shares: obj.forward_count ?? null,
              collects: obj.fav_count ?? null,
              previousValues: null,
              pageIndex: 0,
              coverUrl,
            });
          }
        }
      } else if (platform === 'YouTube') {
        let channelId = bindingId;
        if (!String(channelId).startsWith('UC')) {
          const cidRes = await invokeGatewayRoute({
            endpoint: '/api/v1/youtube/web_v2/get_channel_id',
            method: 'GET',
            queryParams: { channel_handle: bindingId },
          });
          channelId = cidRes.data?.channel_id || channelId;
        }
        const prof = await invokeGatewayRoute({
          endpoint: '/api/v1/youtube/web_v2/get_channel_description',
          method: 'GET',
          queryParams: { channel_id: channelId },
        });
        usedSource = prof.source;
        followers = parseCompactHumanCount(prof.data?.subscriber_count);
        if (includeWorks) {
          const seenIds = new Set();
          const vRes = await invokeGatewayRoute({
            endpoint: '/api/v1/youtube/web_v2/get_channel_videos',
            method: 'GET',
            queryParams: { channel_id: channelId },
          });
          for (const v of vRes.data?.videos || []) {
            seenIds.add(String(v.video_id));
            works.push({
              id: String(v.video_id),
              title: v.title || '',
              url: `https://www.youtube.com/watch?v=${v.video_id}`,
              publishedAt: fetchedAt,
              fetchedAt,
              views: parseCompactHumanCount(v.view_count),
              likes: null,
              comments: null,
              shares: null,
              collects: null,
              previousValues: null,
              pageIndex: 0,
              coverUrl: v.thumbnails?.[0]?.url || null,
            });
          }
          const sRes = await invokeGatewayRoute({
            endpoint: '/api/v1/youtube/web/get_channel_short_videos',
            method: 'GET',
            queryParams: { channel_id: channelId },
          });
          for (const v of sRes.data?.videos || []) {
            if (seenIds.has(String(v.video_id))) continue;
            seenIds.add(String(v.video_id));
            works.push({
              id: String(v.video_id),
              title: v.title || '',
              url: `https://www.youtube.com/shorts/${v.video_id}`,
              publishedAt: fetchedAt,
              fetchedAt,
              views: parseCompactHumanCount(v.number_of_views ?? v.view_count),
              likes: null,
              comments: null,
              shares: null,
              collects: null,
              previousValues: null,
              pageIndex: 0,
              coverUrl: v.thumbnails?.[0]?.url || null,
            });
          }
        }
      } else if (platform === 'TikTok') {
        const prof = await invokeGatewayRoute({
          endpoint: '/api/v1/tiktok/web/fetch_user_profile',
          method: 'GET',
          queryParams: { uniqueId: bindingId },
        });
        usedSource = prof.source;
        if (prof.data?.statusCode === 10202) {
          throw new Error(`TikTok 账号不存在: ${bindingId}`);
        }
        followers = prof.data?.userInfo?.stats?.followerCount !== undefined
          ? Number(prof.data.userInfo.stats.followerCount)
          : null;
        if (includeWorks) {
          const wRes = await invokeGatewayRoute({
            endpoint: '/api/v1/tiktok/app/v3/fetch_user_post_videos',
            method: 'GET',
            queryParams: { secUid: bindingId, max_cursor: '0', count: '20' },
          });
          for (const a of wRes.data?.aweme_list || []) {
            works.push({
              id: String(a.aweme_id),
              title: a.desc || '',
              url: `https://www.tiktok.com/@${a.author?.unique_id || bindingId}/video/${a.aweme_id}`,
              publishedAt: a.create_time ? new Date(Number(a.create_time) * 1000).toISOString() : fetchedAt,
              fetchedAt,
              views: a.statistics?.play_count ?? null,
              likes: a.statistics?.digg_count ?? null,
              comments: a.statistics?.comment_count ?? null,
              shares: a.statistics?.share_count ?? null,
              collects: a.statistics?.collect_count ?? null,
              previousValues: null,
              pageIndex: 0,
              coverUrl: a.video?.cover_original_scale?.url_list?.[0]
                || a.video?.cover?.url_list?.[0]
                || a.image_post_info?.image_post_cover?.display_image?.url_list?.[0]
                || null,
            });
          }
        }
      }

      return { followers, works, warning, source: usedSource };
    };

    window.__INCHWISE_E2E_LAST_OPEN_URL__ = null;
    window.__INCHWISE_TRAY_NAV_EVENT__ = null;
    window.__INCHWISE_TRAY_HIDDEN__ = false;
    window.__INCHWISE_SHOW_MAIN_COUNT__ = 0;
    window.__INCHWISE_MOCK_FAULTS__ = clone(initialSeed.faults || {});
    window.__INCHWISE_SET_MOCK_FAULT__ = (cmd, fault) => {
      if (!window.__INCHWISE_MOCK_FAULTS__) window.__INCHWISE_MOCK_FAULTS__ = {};
      if (fault === null || fault === undefined || fault === false) {
        delete window.__INCHWISE_MOCK_FAULTS__[cmd];
      } else {
        window.__INCHWISE_MOCK_FAULTS__[cmd] = fault;
      }
    };
    window.__INCHWISE_CLEAR_MOCK_FAULTS__ = () => {
      window.__INCHWISE_MOCK_FAULTS__ = {};
    };
    const setDomTrayVisible = (vis) => {
      if (typeof document !== 'undefined' && document.documentElement) {
        document.documentElement.dataset.trayVisible = vis ? 'true' : 'false';
      }
    };
    if (typeof document !== 'undefined') {
      if (document.documentElement) setDomTrayVisible(true);
      document.addEventListener('DOMContentLoaded', () => {
        setDomTrayVisible(!window.__INCHWISE_TRAY_HIDDEN__);
      }, { once: true });
    }

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen(event, handler) {
        if (!listeners.has(event)) listeners.set(event, new Set());
        listeners.get(event).add(handler);
        return () => listeners.get(event)?.delete(handler);
      },
      async openExternalUrl(url) {
        window.__INCHWISE_E2E_LAST_OPEN_URL__ = url;
      },
      async openLocalDirectory() {},
      async invoke(cmd, args = {}) {
        switch (cmd) {
          case 'ping': return 'pong';
          case 'app_info': return { name: 'Inchwise Desktop', version: '1.0.0', platform: 'macos', arch: 'aarch64', rootDir: '/tmp/inchwise-e2e-isolated', isIsolatedRoot: true, stateSchemaVersion: 2 };
          case 'workspace_startup_status': return { ready: true, startupError: null };
          case 'get_workspace_snapshot': return buildSnapshot();
          case 'get_safe_data_dir': return { rootDir: '/tmp/inchwise-e2e-isolated', backupsDir: '/tmp/inchwise-e2e-isolated/backups', isIsolatedRoot: true };
          case 'list_backups': return clone(state.backups);
          case 'create_backup': {
            const b = { fileName: `backup_${Date.now()}.json`, sizeBytes: 4096 };
            state.backups.unshift(b);
            return b;
          }
          case 'restore_backup': {
            return { message: `已从 ${args.fileName} 恢复工作区`, snapshot: buildSnapshot() };
          }
          case 'create_account': {
            const inp = args.input || {};
            const cleanUrl = validateOptionalHttpUrl(inp.url);
            const id = `acc_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`;
            const acc = {
              id,
              brand: String(inp.brand || '').trim(),
              platform: normalizePlatform(inp.platform),
              displayName: String(inp.displayName || '').trim() || '新建账号',
              url: cleanUrl || 'https://example.com',
              enabled: true,
              notes: String(inp.notes || ''),
              avatarUrl: null,
            };
            state.accounts.push(acc);
            if (inp.followerBindingId) {
              state.platformBindings[id] = { id: inp.followerBindingId, platform: acc.platform };
            }
            bump('create_account');
            return clone(acc);
          }
          case 'update_account': {
            const inp = args.input || {};
            const acc = state.accounts.find((a) => a.id === inp.id);
            if (!acc) throw new Error(`账号不存在: ${inp.id}`);
            if (inp.brand !== undefined && inp.brand !== null) acc.brand = inp.brand;
            if (inp.platform !== undefined && inp.platform !== null) acc.platform = normalizePlatform(inp.platform);
            if (inp.displayName !== undefined && inp.displayName !== null) acc.displayName = inp.displayName;
            if (inp.url !== undefined && inp.url !== null) acc.url = validateOptionalHttpUrl(inp.url);
            if (inp.notes !== undefined && inp.notes !== null) acc.notes = inp.notes;
            if (inp.enabled !== undefined && inp.enabled !== null) acc.enabled = inp.enabled;
            bump('update_account');
            return clone(acc);
          }
          case 'set_account_enabled': {
            const acc = state.accounts.find((a) => a.id === args.id);
            if (!acc) throw new Error(`账号不存在: ${args.id}`);
            acc.enabled = Boolean(args.enabled);
            bump('set_account_enabled');
            return clone(acc);
          }
          case 'rename_brand': {
            const from = String(args.from ?? '').trim();
            const to = String(args.to ?? '').trim();
            if (!from || !to || from === to) {
              throw new Error('品牌名无效或未变更。');
            }
            const hasSource = state.accounts.some((a) => a.brand === from);
            if (!hasSource) {
              throw new Error('找不到原品牌。');
            }
            const hasConflict = state.accounts.some((a) => a.brand === to);
            if (hasConflict) {
              throw new Error('目标品牌名称已存在。');
            }
            for (const acc of state.accounts) {
              if (acc.brand === from) acc.brand = to;
            }
            bump('rename_brand');
            return state.accounts.map((a) => clone(a));
          }
          case 'delete_account': {
            const idx = state.accounts.findIndex((a) => a.id === args.id);
            if (idx === -1) throw new Error(`账号不存在: ${args.id}`);
            const [removed] = state.accounts.splice(idx, 1);
            const snaps = state.accountSnapshots.filter((s) => s.accountId === args.id);
            state.accountSnapshots = state.accountSnapshots.filter((s) => s.accountId !== args.id);
            const undoId = `undo_${Date.now()}`;
            state.deletedUndoStack.set(undoId, { account: removed, snaps, binding: state.platformBindings[args.id] || null });
            delete state.platformBindings[args.id];
            bump('delete_account');
            return { undoId, displayName: removed.displayName };
          }
          case 'undo_delete_account': {
            const key = args.undoId || Array.from(state.deletedUndoStack.keys()).pop();
            const entry = key ? state.deletedUndoStack.get(key) : null;
            if (!entry) throw new Error('无可撤销的删除记录');
            state.deletedUndoStack.delete(key);
            state.accounts.push(entry.account);
            state.accountSnapshots.push(...entry.snaps);
            if (entry.binding) state.platformBindings[entry.account.id] = entry.binding;
            bump('undo_delete_account');
            return { restoredAccountId: entry.account.id };
          }
          case 'bind_account': {
            const inp = args.input || {};
            const acc = state.accounts.find((a) => a.id === inp.id);
            if (!acc) throw new Error(`账号不存在: ${inp.id}`);
            if (inp.url) acc.url = validateOptionalHttpUrl(inp.url);
            state.platformBindings[acc.id] = { id: inp.remoteId, platform: normalizePlatform(inp.platform || acc.platform) };
            if (inp.displayName) acc.displayName = inp.displayName;
            bump('bind_account');
            return clone(acc);
          }
          case 'unbind_account': {
            delete state.platformBindings[args.id];
            bump('unbind_account');
            return true;
          }
          case 'parse_chinese_number': return parseCnNumber(args.raw);
          case 'normalize_civil_date': return normalizeCivilDate(args.raw);
          case 'record_account_snapshot': {
            const snapFault = window.__INCHWISE_MOCK_FAULTS__?.record_account_snapshot;
            if (snapFault && snapFault !== 'conflict' && !snapFault.conflict) {
              throw new Error(typeof snapFault === 'string' ? snapFault : (snapFault.message || '注入快照持久化错误'));
            }
            const inp = args.input || {};
            const followers = inp.followersRaw ? parseCnNumber(inp.followersRaw) : Number(inp.followers ?? 0);
            if (!Number.isFinite(followers) || followers < 0 || followers > 1000000000000) throw new Error('粉丝数无效');
            const date = normalizeCivilDate(inp.date);
            const capturedAt = inp.capturedAt || new Date().toISOString();
            const source = inp.source || 'manual';
            const existingActive = state.accountSnapshots.find(
              (s) => s.status === 'active' && s.accountId === inp.accountId && s.date === date,
            );
            const forceConflict = snapFault === 'conflict' || Boolean(snapFault?.conflict)
              || (Boolean(existingActive) && source !== 'manual' && existingActive.capturedAt > capturedAt);
            const snap = {
              id: `snap_${forceConflict ? 'pending' : 'manual'}_${Date.now()}`,
              accountId: inp.accountId,
              date,
              followers,
              views: inp.viewsRaw ? parseCnNumber(inp.viewsRaw) : (inp.views ?? null),
              likes: inp.likesRaw ? parseCnNumber(inp.likesRaw) : (inp.likes ?? null),
              works: inp.worksRaw ? parseCnNumber(inp.worksRaw) : (inp.works ?? null),
              source,
              capturedAt,
              status: forceConflict ? 'pending' : (inp.statusOverride || 'active'),
              submittedBy: source === 'manual' ? 'manual' : source,
              submittedAt: new Date().toISOString(),
              decidedAt: forceConflict ? '' : new Date().toISOString(),
              previousValuesNote: existingActive ? `覆盖前: ${existingActive.followers}` : '',
            };
            if (forceConflict) {
              state.accountSnapshots.push(snap);
              bump('record_account_snapshot');
              return { snapshot: clone(snap), keptExisting: true, conflictPending: true };
            }
            state.accountSnapshots = state.accountSnapshots.filter(
              (s) => !(s.status === 'active' && s.accountId === snap.accountId && s.date === snap.date),
            );
            state.accountSnapshots.push(snap);
            bump('record_account_snapshot');
            return { snapshot: clone(snap), keptExisting: false, conflictPending: false };
          }
          case 'delete_account_snapshot': {
            state.accountSnapshots = state.accountSnapshots.filter((s) => s.id !== args.id);
            bump('delete_account_snapshot');
            return true;
          }
          case 'list_pending_snapshots': {
            const pending = state.accountSnapshots
              .filter((s) => s.status === 'pending' && (!args.accountId || s.accountId === args.accountId))
              .map((s) => ({
                snapshot: clone(s),
                newerActiveConflict: state.accountSnapshots.find(
                  (a) => a.status === 'active' && a.accountId === s.accountId && a.date === s.date && a.capturedAt > s.capturedAt,
                ) || null,
              }));
            return pending;
          }
          case 'approve_pending_snapshot': {
            const p = state.accountSnapshots.find((s) => s.id === args.id);
            if (!p) throw new Error(`找不到待审快照: ${args.id}`);
            if (p.status !== 'pending') {
              throw new Error('该快照已不是待审状态。');
            }
            const force = Boolean(args.force);
            const nowIso = new Date().toISOString();
            p.decidedAt = nowIso;
            const newerActive = !force
              ? state.accountSnapshots.find(
                  (a) => a.status === 'active' && a.accountId === p.accountId && a.date === p.date && a.capturedAt > p.capturedAt,
                ) || null
              : null;
            if (newerActive) {
              p.status = 'rejected';
              const note = newerActive.followers === p.followers
                ? `没有采用：这一天已有同样的数，而且更新（${newerActive.source}）`
                : `没有采用：这一天已有更新的数据（${newerActive.followers}，${newerActive.source}）`;
              p.previousValuesNote = p.previousValuesNote ? `${p.previousValuesNote}; ${note}` : note;
              bump('approve_pending_snapshot');
              return clone(p);
            }
            const existingActive = state.accountSnapshots.find(
              (s) => s.status === 'active' && s.accountId === p.accountId && s.date === p.date && s.id !== p.id,
            );
            if (existingActive) {
              state.accountSnapshots = state.accountSnapshots.filter((s) => s.id !== existingActive.id);
              const audit = formatAuditNote(existingActive);
              const noteParts = [];
              if (existingActive.previousValuesNote && String(existingActive.previousValuesNote).trim()) {
                noteParts.push(String(existingActive.previousValuesNote).trim());
              }
              if (p.previousValuesNote && String(p.previousValuesNote).trim()) {
                noteParts.push(String(p.previousValuesNote).trim());
              }
              noteParts.push(audit);
              p.previousValuesNote = noteParts.join('; ');
              if (p.source !== 'manual') {
                if (p.views === null || p.views === undefined) p.views = existingActive.views ?? null;
                if (p.likes === null || p.likes === undefined) p.likes = existingActive.likes ?? null;
                if (p.works === null || p.works === undefined) p.works = existingActive.works ?? null;
              }
            }
            p.status = 'active';
            bump('approve_pending_snapshot');
            return clone(p);
          }
          case 'reject_pending_snapshot': {
            const p = state.accountSnapshots.find((s) => s.id === args.id && s.status === 'pending');
            if (!p) throw new Error(`待审核记录不存在: ${args.id}`);
            p.status = 'rejected';
            p.decidedAt = new Date().toISOString();
            bump('reject_pending_snapshot');
            return clone(p);
          }
          case 'scan_agent_inbox': {
            if (state.agentInboxQueue) {
              const q = state.agentInboxQueue;
              state.agentInboxQueue = null;
              for (const snap of q.pendingSnapshots || []) {
                state.accountSnapshots.push(snap);
              }
              if ((q.pendingSnapshots || []).length > 0) bump('scan_agent_inbox');
              return {
                importedCount: (q.pendingSnapshots || []).length,
                rejectedFiles: clone(q.rejectedFiles || []),
                processedFiles: clone(q.processedFiles || []),
              };
            }
            return { importedCount: 0, rejectedFiles: [], processedFiles: [] };
          }
          case 'save_csv_mapping': {
            state.accountCsvMappings.push(args.input);
            return clone(args.input);
          }
          case 'preview_csv_import': {
            const inp = args.input || {};
            const { headers, rows } = parseCsvLines(inp.csvText || '');
            if (headers.length === 0) {
              throw new Error('CSV 文件为空或缺少表头。');
            }
            const headerIndex = new Map();
            for (let hi = 0; hi < headers.length; hi += 1) {
              const h = headers[hi];
              if (!h) continue;
              if (headerIndex.has(h)) {
                throw new Error(`CSV 表头存在重复列名：「${h}」`);
              }
              headerIndex.set(h, hi);
            }
            const selectedCols = new Set();
            const resolveMappedIdx = (col, required) => {
              const clean = String(col ?? '').trim();
              if (!clean) {
                if (required) throw new Error('映射缺少必需列名。');
                return -1;
              }
              if (selectedCols.has(clean)) {
                throw new Error(`不能把多个字段映射到同一列：「${clean}」`);
              }
              selectedCols.add(clean);
              if (!headerIndex.has(clean)) {
                throw new Error(`CSV 中找不到列：「${clean}」`);
              }
              return headerIndex.get(clean);
            };
            const dIdx = resolveMappedIdx(inp.mapping?.dateColumn, true);
            const fIdx = resolveMappedIdx(inp.mapping?.followersColumn, true);
            const vIdx = resolveMappedIdx(inp.mapping?.viewsColumn, false);
            resolveMappedIdx(inp.mapping?.likesColumn, false);
            resolveMappedIdx(inp.mapping?.worksColumn, false);
            const validRows = [];
            const invalidRows = [];
            let willInsertCount = 0;
            let willOverwriteCount = 0;
            rows.forEach((cols, i) => {
              try {
                const date = normalizeCivilDate(cols[dIdx]);
                const followers = parseCnNumber(cols[fIdx]);
                const views = vIdx >= 0 && cols[vIdx] ? parseCnNumber(cols[vIdx]) : null;
                const exists = state.accountSnapshots.some(
                  (s) => s.accountId === inp.accountId && s.status === 'active' && s.date === date,
                );
                if (exists) willOverwriteCount += 1;
                else willInsertCount += 1;
                validRows.push({
                  lineNumber: i + 2,
                  date,
                  followers,
                  views,
                  likes: null,
                  works: null,
                  willOverwrite: exists,
                });
              } catch (e) {
                invalidRows.push({
                  lineNumber: i + 2,
                  reason: String(e.message || e),
                  rawSummary: cols.join(','),
                });
              }
            });
            return {
              headers,
              validRows,
              invalidRows,
              willInsertCount,
              willOverwriteCount,
            };
          }
          case 'commit_csv_import': {
            const inp = args.input || {};
            const preview = await this.invoke('preview_csv_import', {
              input: { accountId: inp.accountId, csvText: inp.csvText, mapping: inp.mapping },
            });
            for (const row of preview.validRows) {
              await this.invoke('record_account_snapshot', {
                input: { accountId: inp.accountId, date: row.date, followers: row.followers, views: row.views, source: 'csv' },
              });
            }
            bump('commit_csv_import');
            return { importedCount: preview.validRows.length };
          }
          case 'save_work_review': {
            const fault = window.__INCHWISE_MOCK_FAULTS__?.save_work_review;
            if (fault) {
              throw new Error(typeof fault === 'string' ? fault : (fault.message || '写入 state.json 失败：EACCES permission denied'));
            }
            const inp = args.input || {};
            const saved = {
              localVideoPath: inp.localVideoPath ?? null,
              shortcomings: inp.shortcomings ?? '',
              improvements: inp.improvements ?? '',
              updatedAt: new Date().toISOString(),
              checklist: { step1Compare: 'done', step2Watch: 'done', step3Notes: (inp.shortcomings || inp.improvements) ? 'done' : 'partial' },
            };
            state.workReviews[inp.workId] = saved;
            bump('save_work_review');
            return clone(saved);
          }
          case 'load_work_comments': {
            const file = state.commentsByWork[args.workId] || null;
            return { file: clone(file), insights: file ? analyzeComments(file.comments) : null };
          }
          case 'save_work_comments': {
            state.commentsByWork[args.file.workId] = clone(args.file);
            return { file: clone(args.file), insights: analyzeComments(args.file.comments) };
          }
          case 'get_work_growth_history': {
            const map = state.workGrowthHistory[args.accountId] || {};
            if (args.workId) return { [args.workId]: clone(map[args.workId] || []) };
            return clone(map);
          }
          case 'create_publish_schedule': {
            const inp = args.input || {};
            const item = {
              id: `sched_${Date.now()}`,
              title: inp.title,
              brand: inp.brand,
              platforms: clone(inp.platforms || []),
              scheduledDay: inp.scheduledDay,
              status: inp.status || 'planned',
              notes: inp.notes || '',
              benchmarkVideoId: inp.benchmarkVideoId ?? null,
              linkedWorkId: inp.linkedWorkId ?? null,
              createdAt: new Date().toISOString(),
              updatedAt: new Date().toISOString(),
            };
            state.publishSchedules.push(item);
            bump('create_publish_schedule');
            return clone(item);
          }
          case 'update_publish_schedule': {
            const inp = args.input || {};
            const item = state.publishSchedules.find((s) => s.id === inp.id);
            if (!item) throw new Error(`排期不存在: ${inp.id}`);
            Object.assign(item, {
              ...(inp.title !== undefined && inp.title !== null ? { title: inp.title } : {}),
              ...(inp.brand !== undefined && inp.brand !== null ? { brand: inp.brand } : {}),
              ...(inp.platforms !== undefined && inp.platforms !== null ? { platforms: inp.platforms } : {}),
              ...(inp.scheduledDay !== undefined && inp.scheduledDay !== null ? { scheduledDay: inp.scheduledDay } : {}),
              ...(inp.status !== undefined && inp.status !== null ? { status: inp.status } : {}),
              ...(inp.notes !== undefined && inp.notes !== null ? { notes: inp.notes } : {}),
              updatedAt: new Date().toISOString(),
            });
            bump('update_publish_schedule');
            return clone(item);
          }
          case 'delete_publish_schedule': {
            state.publishSchedules = state.publishSchedules.filter((s) => s.id !== args.id);
            bump('delete_publish_schedule');
            return true;
          }
          case 'reconcile_publish_schedules': return buildReconciledSchedules();
          case 'add_benchmark_account': {
            const inp = args.input || {};
            const cleanPlatform = normalizePlatform(inp.platform);
            const cleanBinding = String(inp.binding ?? inp.remoteId ?? '').trim();
            if (!cleanPlatform || !cleanBinding) {
              throw new Error('对标账号平台和标识不能为空。');
            }
            const existing = state.benchmarkAccounts.find(
              (b) => normalizePlatform(b.platform) === cleanPlatform && (b.binding || b.remoteId) === cleanBinding,
            );
            if (existing) {
              return clone(existing);
            }
            if (state.benchmarkAccounts.length >= 20) {
              throw new Error('对标账号最多 20 个。');
            }
            const item = {
              id: `bench_acc_${Date.now()}`,
              platform: cleanPlatform,
              binding: cleanBinding,
              name: String(inp.name || inp.displayName || cleanBinding).trim(),
              url: inp.url || null,
              addedAt: new Date().toISOString(),
            };
            state.benchmarkAccounts.push(item);
            bump('add_benchmark_account');
            return clone(item);
          }
          case 'remove_benchmark_account': {
            state.benchmarkAccounts = state.benchmarkAccounts.filter((b) => b.id !== args.id);
            bump('remove_benchmark_account');
            return true;
          }
          case 'add_benchmark_video': {
            const inp = args.input || {};
            const cleanPlatform = normalizePlatform(inp.platform);
            if (!API_SUPPORTED_PLATFORMS.has(cleanPlatform)) {
              throw new Error('不支持的对标视频平台。');
            }
            const cleanUrl = String(inp.sourceUrl || '').trim();
            if (!cleanUrl) {
              throw new Error('对标视频链接不能为空。');
            }
            const cleanCanonical = inp.canonicalId ? String(inp.canonicalId).trim() : null;
            const existing = state.benchmarkVideos.find((v) =>
              v.sourceUrl === cleanUrl
              || (normalizePlatform(v.platform) === cleanPlatform && cleanCanonical && (v.canonicalId || v.canonicalID) === cleanCanonical),
            );
            if (existing) {
              let changed = false;
              if (!existing.author && inp.author && String(inp.author).trim()) {
                existing.author = String(inp.author).trim();
                changed = true;
              }
              if (!existing.title && inp.title && String(inp.title).trim()) {
                existing.title = String(inp.title).trim();
                changed = true;
              }
              if (!existing.summaryText && inp.summaryText && String(inp.summaryText).trim()) {
                existing.summaryText = String(inp.summaryText).trim();
                changed = true;
              }
              if (!existing.canonicalId && cleanCanonical) {
                existing.canonicalId = cleanCanonical;
                changed = true;
              }
              if (existing.views == null && inp.views != null) { existing.views = inp.views; changed = true; }
              if (existing.likes == null && inp.likes != null) { existing.likes = inp.likes; changed = true; }
              if (existing.comments == null && inp.comments != null) { existing.comments = inp.comments; changed = true; }
              if (existing.shares == null && inp.shares != null) { existing.shares = inp.shares; changed = true; }
              if (existing.collects == null && inp.collects != null) { existing.collects = inp.collects; changed = true; }
              if (!existing.sourceBenchmarkAccountId && inp.sourceBenchmarkAccountId) {
                existing.sourceBenchmarkAccountId = inp.sourceBenchmarkAccountId;
                changed = true;
              }
              if (changed) {
                existing.updatedAt = new Date().toISOString();
                bump('add_benchmark_video');
              }
              return clone(existing);
            }
            if (state.benchmarkVideos.length >= 200) {
              throw new Error('对标视频最多 200 条。');
            }
            const item = {
              id: `bvid_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`,
              platform: cleanPlatform,
              sourceUrl: cleanUrl,
              canonicalId: cleanCanonical,
              author: inp.author ?? '对标作者',
              title: inp.title ?? '新增对标视频',
              summaryText: inp.summaryText ?? '',
              views: inp.views ?? 12000,
              likes: inp.likes ?? 600,
              comments: inp.comments ?? 40,
              shares: inp.shares ?? 15,
              collects: inp.collects ?? 80,
              durationSeconds: 60,
              localVideoFilename: null,
              coverFilename: null,
              playbackUrl: null,
              coverUrl: null,
              fileSizeBytes: null,
              downloadState: 'pending',
              downloadError: null,
              notes: '',
              transcript: '',
              aiBreakdown: '',
              sourceBenchmarkAccountId: inp.sourceBenchmarkAccountId ?? null,
              addedAt: new Date().toISOString(),
              updatedAt: new Date().toISOString(),
            };
            state.benchmarkVideos.push(item);
            bump('add_benchmark_video');
            return clone(item);
          }
          case 'update_benchmark_video': {
            const inp = args.input || {};
            const item = state.benchmarkVideos.find((v) => v.id === inp.id);
            if (!item) throw new Error(`对标视频不存在: ${inp.id}`);
            if (inp.title !== undefined && inp.title !== null) item.title = inp.title;
            if (inp.author !== undefined && inp.author !== null) item.author = inp.author;
            if (inp.summaryText !== undefined && inp.summaryText !== null) item.summaryText = inp.summaryText;
            if (inp.notes !== undefined && inp.notes !== null) item.notes = inp.notes;
            if (inp.transcript !== undefined && inp.transcript !== null) item.transcript = inp.transcript;
            if (inp.aiBreakdown !== undefined && inp.aiBreakdown !== null) item.aiBreakdown = inp.aiBreakdown;
            item.updatedAt = new Date().toISOString();
            bump('update_benchmark_video');
            return clone(item);
          }
          case 'delete_benchmark_video': {
            state.benchmarkVideos = state.benchmarkVideos.filter((v) => v.id !== args.videoId);
            bump('delete_benchmark_video');
            return true;
          }
          case 'attach_local_benchmark_video':
          case 'remove_benchmark_video_local_file': {
            const item = state.benchmarkVideos.find((v) => v.id === args.videoId);
            if (!item) throw new Error(`对标视频不存在: ${args.videoId}`);
            return clone(item);
          }
          case 'search_gateway_users':
          case 'resolve_gateway_account': {
            const query = String(args.keyword ?? args.input ?? '').trim();
            return await searchPlatformCandidates(args.platform, query);
          }
          case 'refresh_account_data': {
            const acc = state.accounts.find((a) => a.id === args.accountId);
            if (!acc) throw new Error(`找不到这个账号: ${args.accountId}`);
            const platform = normalizePlatform(acc.platform);
            if (!API_SUPPORTED_PLATFORMS.has(platform)) {
              throw new Error(`平台「${acc.platform}」暂不支持数据网关采集。`);
            }
            const binding = state.platformBindings[acc.id];
            if (!binding || !binding.id) {
              throw new Error('该账号尚未绑定平台 ID，请先绑定。');
            }
            emit('gateway://refresh-progress', {
              accountId: acc.id,
              stage: 'profile',
              message: `正在拉取 ${acc.displayName}…`,
              done: 0,
              total: 2,
            });
            const fetched = await fetchPlatformProfileAndWorks(platform, String(binding.id), true);
            const today = localCivilDateKey(0);
            if (fetched.followers !== null && fetched.followers !== undefined) {
              const latest = state.accountSnapshots
                .filter((s) => s.accountId === acc.id && s.status === 'active')
                .sort((a, b) => b.date.localeCompare(a.date))[0];
              state.accountSnapshots = state.accountSnapshots.filter(
                (s) => !(s.accountId === acc.id && s.status === 'active' && s.date === today),
              );
              state.accountSnapshots.push({
                id: `snap_ref_${acc.id}_${Date.now()}`,
                accountId: acc.id,
                date: today,
                followers: fetched.followers,
                views: latest?.views ?? null,
                likes: latest?.likes ?? null,
                works: fetched.works.length > 0 ? fetched.works.length : (latest?.works ?? null),
                source: fetched.source,
                capturedAt: new Date().toISOString(),
                status: 'active',
                submittedBy: 'gateway',
                submittedAt: new Date().toISOString(),
                decidedAt: new Date().toISOString(),
                previousValuesNote: '',
              });
            }
            if (fetched.works.length > 0) {
              state.followerWorks[acc.id] = fetched.works.slice(0, 60);
            }
            emit('gateway://refresh-progress', {
              accountId: acc.id,
              stage: 'done',
              message: `${acc.displayName} 刷新完成`,
              done: 2,
              total: 2,
            });
            bump('refresh_account_data');
            return {
              accountId: acc.id,
              followers: fetched.followers,
              worksKept: (state.followerWorks[acc.id] || []).length,
              warning: fetched.warning,
              source: fetched.source,
            };
          }
          case 'refresh_all_accounts': {
            if (state.slowRefreshDelayMs > 0) {
              await new Promise((r) => setTimeout(r, state.slowRefreshDelayMs));
            }
            const eligible = state.accounts.filter((a) => {
              const plat = normalizePlatform(a.platform);
              return a.enabled && Boolean(state.platformBindings[a.id]?.id) && API_SUPPORTED_PLATFORMS.has(plat);
            });
            const totalAccounts = Math.max(eligible.length, 1);
            const results = [];
            const errors = {};
            for (let idx = 0; idx < eligible.length; idx += 1) {
              const acc = eligible[idx];
              emit('gateway://refresh-progress', {
                accountId: acc.id,
                stage: 'refresh',
                message: `正在同步 ${acc.displayName}…`,
                done: idx + 1,
                total: totalAccounts,
              });
              try {
                const res = await this.invoke('refresh_account_data', { accountId: acc.id });
                results.push(res);
              } catch (err) {
                errors[acc.id] = redactSecretFromMessage(err?.message || String(err));
              }
            }
            if (results.length > 0) {
              bump('refresh_all_accounts');
            }
            return { updatedCount: results.length, results, errors };
          }
          case 'refresh_benchmarks': {
            const idsArg = Array.isArray(args.benchmarkIds) ? args.benchmarkIds : null;
            const targets = idsArg
              ? state.benchmarkAccounts.filter((b) => idsArg.includes(b.id))
              : [...state.benchmarkAccounts];
            const today = localCivilDateKey(0);
            const errors = {};
            let updatedCount = 0;
            for (let idx = 0; idx < targets.length; idx += 1) {
              const b = targets[idx];
              const plat = normalizePlatform(b.platform);
              const bindingId = String(b.binding || b.remoteId || '').trim();
              if (!API_SUPPORTED_PLATFORMS.has(plat) || !bindingId) {
                errors[b.id] = '对标博主缺少有效平台或绑定 ID';
                continue;
              }
              try {
                const fetched = await fetchPlatformProfileAndWorks(plat, bindingId, true);
                if (fetched.followers !== null && fetched.followers !== undefined) {
                  const existingSnaps = Array.isArray(state.benchmarkSnapshots[b.id])
                    ? [...state.benchmarkSnapshots[b.id]]
                    : [];
                  const idxToday = existingSnaps.findIndex((s) => s.day === today);
                  const snap = { day: today, followers: fetched.followers, at: new Date().toISOString() };
                  if (idxToday !== -1) existingSnaps[idxToday] = snap;
                  else existingSnaps.push(snap);
                  state.benchmarkSnapshots[b.id] = existingSnaps;
                }
                state.benchmarkWorks[b.id] = {
                  fetchedAt: new Date().toISOString(),
                  works: fetched.works,
                };
                updatedCount += 1;
              } catch (err) {
                errors[b.id] = redactSecretFromMessage(err?.message || String(err));
              }
            }
            if (updatedCount > 0) {
              bump('refresh_benchmarks');
            }
            return { updatedCount, errors };
          }
          case 'test_gateway_connection': {
            const source = args.source === 'tikHub' ? 'tikHub' : 'monid';
            const rawInputKey = typeof args.temporaryApiKey === 'string' ? args.temporaryApiKey : '';
            const key = normalizeGatewayKey(rawInputKey || (source === 'tikHub' ? state.tikhubKey : state.monidKey));
            if (!key) {
              throw new Error(source === 'tikHub' ? '未配置 TikHub API Key' : '未配置 Monid API Key');
            }
            if (source === 'monid') {
              if (!urls.monid) {
                throw new Error('未配置 Monid 服务地址');
              }
              const whoRes = await fetch(`${urls.monid}/v1/auth/whoami`, {
                headers: { Authorization: `Bearer ${key}` },
              });
              if (!whoRes.ok) {
                const errMsg = await readJsonOrTextError(whoRes);
                throw new Error(redactSecretFromMessage(`Monid 鉴权失败 HTTP ${whoRes.status}: ${errMsg}`, [key]));
              }
              const timeoutMs = Number(window.__INCHWISE_MOCK_FAULTS__?.gatewayTimeoutMs || 0);
              const balRes = await fetch(`${urls.monid}/v1/wallet/balance`, {
                headers: { Authorization: `Bearer ${key}` },
                ...(timeoutMs > 0 ? { signal: AbortSignal.timeout(timeoutMs) } : {}),
              });
              if (!balRes.ok) {
                const errMsg = await readJsonOrTextError(balRes);
                throw new Error(redactSecretFromMessage(`Monid /v1/wallet/balance HTTP ${balRes.status}: ${errMsg}`, [key]));
              }
              const wallet = await balRes.json();
              const rawBal = wallet?.balanceUsd ?? wallet?.balance?.value;
              const bal = Number(rawBal);
              if (rawBal === null || rawBal === undefined || !Number.isFinite(bal)) {
                throw new Error('Monid 钱包余额响应缺少有效 balanceUsd');
              }
              return {
                source: 'monid',
                ok: true,
                balanceUsd: bal,
                heldUsd: wallet?.heldUsd !== undefined ? Number(wallet.heldUsd) : 0,
                freeCreditUsd: wallet?.freeCreditUsd !== undefined ? Number(wallet.freeCreditUsd) : 0,
                currency: wallet?.currency || 'USD',
                accountLabel: wallet?.accountId || null,
                topupUrl: 'https://monid.ai',
                monthlyQuotaUsed: null,
                monthlyQuotaLimit: null,
                summary: `Monid 已连通 · 钱包余额 $${bal.toFixed(2)}`,
              };
            }
            if (!urls.tikhub) {
              throw new Error('未配置 TikHub 服务地址');
            }
            state.tikhubUsedCount += 1;
            const infoRes = await fetch(`${urls.tikhub}/api/v1/tikhub/user/get_user_info`, {
              headers: { Authorization: `Bearer ${key}` },
            });
            if (!infoRes.ok) {
              const errMsg = await readJsonOrTextError(infoRes);
              throw new Error(redactSecretFromMessage(`TikHub 鉴权失败 HTTP ${infoRes.status}: ${errMsg}`, [key]));
            }
            const info = await infoRes.json();
            if (info?.code !== undefined && info.code !== 200) {
              throw new Error(`TikHub 接口异常 code=${info.code}: ${info.message || ''}`);
            }
            if (info?.user_data?.account_disabled) {
              throw new Error('TikHub 账号已被禁用');
            }
            const rawTikHubBal = info?.user_data?.balance;
            const tikHubBal = rawTikHubBal !== undefined && rawTikHubBal !== null ? Number(rawTikHubBal) : null;
            if (tikHubBal !== null && !Number.isFinite(tikHubBal)) {
              throw new Error('TikHub 账户余额格式无效');
            }
            const freeCreditUsd = info?.user_data?.free_credit !== undefined && info?.user_data?.free_credit !== null
              ? Number(info.user_data.free_credit)
              : null;
            const accountLabel = info?.api_key_data?.api_key_name || null;
            return {
              source: 'tikHub',
              ok: true,
              balanceUsd: tikHubBal,
              heldUsd: null,
              freeCreditUsd,
              currency: 'USD',
              accountLabel,
              topupUrl: 'https://api.tikhub.io',
              monthlyQuotaUsed: state.tikhubUsedCount,
              monthlyQuotaLimit: 5000,
              summary: `TikHub 已连通${tikHubBal !== null ? ` · 余额 $${tikHubBal.toFixed(2)}` : ''}`,
            };
          }
          case 'get_monid_wallet_balance': {
            if (!normalizeGatewayKey(state.monidKey)) {
              throw new Error('请先在服务设置中配置 Monid API 密钥。');
            }
            return await this.invoke('test_gateway_connection', { source: 'monid' });
          }
          case 'get_tikhub_monthly_usage': return buildTikHubUsage();
          case 'get_gateway_connectivity': {
            let monid = null;
            if (normalizeGatewayKey(state.monidKey)) {
              try {
                monid = await this.invoke('test_gateway_connection', { source: 'monid' });
              } catch (err) {
                monid = {
                  source: 'monid',
                  ok: false,
                  balanceUsd: null,
                  heldUsd: null,
                  freeCreditUsd: null,
                  currency: 'USD',
                  accountLabel: null,
                  topupUrl: 'https://monid.ai',
                  monthlyQuotaUsed: null,
                  monthlyQuotaLimit: null,
                  summary: redactSecretFromMessage(err?.message || String(err)),
                };
              }
            }
            let tikhub = null;
            if (normalizeGatewayKey(state.tikhubKey)) {
              try {
                tikhub = await this.invoke('test_gateway_connection', { source: 'tikHub' });
              } catch (err) {
                tikhub = {
                  source: 'tikHub',
                  ok: false,
                  balanceUsd: null,
                  heldUsd: null,
                  freeCreditUsd: null,
                  currency: 'USD',
                  accountLabel: null,
                  topupUrl: 'https://api.tikhub.io',
                  monthlyQuotaUsed: state.tikhubUsedCount,
                  monthlyQuotaLimit: 5000,
                  summary: redactSecretFromMessage(err?.message || String(err)),
                };
              }
            }
            return {
              dataSource: state.dataSource,
              monid,
              tikhub,
              tikhubUsage: buildTikHubUsage(),
            };
          }
          case 'get_credential_status': return buildCredStatus();
          case 'save_credentials': {
            const inp = args.input || {};
            if (inp.monidApiKey?.action === 'set') state.monidKey = inp.monidApiKey.value;
            if (inp.monidApiKey?.action === 'remove') state.monidKey = '';
            if (inp.tikhubApiKey?.action === 'set') state.tikhubKey = inp.tikhubApiKey.value;
            if (inp.tikhubApiKey?.action === 'remove') state.tikhubKey = '';
            if (inp.aiApiKey?.action === 'set') state.aiKey = inp.aiApiKey.value;
            if (inp.aiApiKey?.action === 'remove') state.aiKey = '';
            if (inp.aiBaseUrl?.action === 'set') state.aiBaseUrl = inp.aiBaseUrl.value;
            if (inp.aiBaseUrl?.action === 'resetDefault') state.aiBaseUrl = urls.deepseek || '';
            if (inp.aiModel?.action === 'set') state.aiModel = inp.aiModel.value;
            if (inp.aiModel?.action === 'resetDefault') state.aiModel = 'deepseek-flash';
            if (inp.dataSource) state.dataSource = inp.dataSource;
            bump('save_credentials');
            return buildCredStatus();
          }
          case 'migrate_keychain_credentials': return { migratedProviders: [], status: buildCredStatus() };
          case 'test_ai_connection': {
            const inp = args.input || {};
            const apiKey = normalizeGatewayKey(inp.apiKey || state.aiKey);
            if (!apiKey) {
              throw new Error('未配置 AI API Key');
            }
            const target = resolveAiBaseUrl(inp.baseUrl || '');
            if (!target) {
              throw new Error('未配置 AI Base URL');
            }
            const res = await fetch(`${target}/models`, {
              headers: { Authorization: `Bearer ${apiKey}` },
            });
            if (!res.ok) {
              const errMsg = await readJsonOrTextError(res);
              throw new Error(redactSecretFromMessage(`AI /models HTTP ${res.status}: ${errMsg}`, [apiKey]));
            }
            const json = await res.json();
            if (json?.error) throw new Error(json.error.message || 'AI error');
            const count = Array.isArray(json?.data) ? json.data.length : 0;
            return { ok: true, message: `连通成功，检测到模型数 ${count}（${inp.model || state.aiModel}）` };
          }
          case 'analyze_work_comments_local': {
            const file = state.commentsByWork[args.workId];
            return file ? analyzeComments(file.comments) : null;
          }
          case 'get_brand_comment_insights': {
            const allComments = Object.values(state.commentsByWork).flatMap((f) => f.comments || []);
            return { insights: analyzeComments(allComments), works: Object.keys(state.commentsByWork).length };
          }
          case 'summarize_work_comments_ai': {
            const apiKey = normalizeGatewayKey(state.aiKey);
            if (!apiKey) {
              throw new Error('请先在设置中配置 AI API 密钥。');
            }
            const target = resolveAiBaseUrl('');
            if (!target) {
              throw new Error('未配置 AI Base URL');
            }
            const commentFile = state.commentsByWork[args.workId];
            const rawComments = Array.isArray(commentFile?.comments) ? commentFile.comments : [];
            if (rawComments.length === 0) {
              throw new Error('暂无已拉取的评论数据，请先拉取评论。');
            }
            const sanitized = [];
            let charCount = 0;
            for (const c of rawComments.slice(0, 80)) {
              const cleanText = String(c?.text || '').trim().slice(0, 300);
              if (!cleanText) continue;
              const entry = `[👍${Number(c?.likes || 0)}] ${cleanText}`;
              if (charCount + entry.length > 8000) break;
              charCount += entry.length;
              sanitized.push(entry);
            }
            const res = await fetch(`${target}/chat/completions`, {
              method: 'POST',
              headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${apiKey}`,
              },
              body: JSON.stringify({
                model: state.aiModel,
                messages: [
                  {
                    role: 'user',
                    content: `分析作品《${args.title || ''}》以下 ${sanitized.length} 条脱敏评论，输出 JSON（含 praisePoints, painPoints, topicIdeas, nextImprovement）：\n${sanitized.join('\n')}`,
                  },
                ],
              }),
            });
            if (!res.ok) {
              const errMsg = await readJsonOrTextError(res);
              throw new Error(redactSecretFromMessage(`AI /chat/completions HTTP ${res.status}: ${errMsg}`, [apiKey]));
            }
            const completion = await res.json();
            if (completion?.error) {
              throw new Error(completion.error.message || 'AI 评论洞察返回错误');
            }
            const choice = completion?.choices?.[0];
            if (!choice) {
              throw new Error('AI 未返回有效 choices');
            }
            if (choice.finish_reason === 'content_filter') {
              throw new Error('AI 响应触发内容安全过滤');
            }
            const rawContent = typeof choice?.message?.content === 'string' ? choice.message.content.trim() : '';
            if (!rawContent) {
              throw new Error('AI 返回了空的评论洞察内容');
            }
            const cleanedJson = rawContent
              .replace(/^```(?:json)?\s*/i, '')
              .replace(/\s*```$/i, '')
              .trim();
            const parsed = JSON.parse(cleanedJson);
            if (
              !Array.isArray(parsed?.praisePoints)
              || !Array.isArray(parsed?.painPoints)
              || !Array.isArray(parsed?.topicIdeas)
              || typeof parsed?.nextImprovement !== 'string'
            ) {
              throw new Error('AI 评论洞察 JSON 结构不完整');
            }
            return {
              praisePoints: parsed.praisePoints,
              painPoints: parsed.painPoints,
              topicIdeas: parsed.topicIdeas,
              nextImprovement: parsed.nextImprovement,
              analyzedCommentCount: sanitized.length,
              generatedAt: new Date().toISOString(),
            };
          }
          case 'transcribe_benchmark_video': {
            const item = state.benchmarkVideos.find((v) => v.id === args.videoId);
            if (!item) throw new Error(`对标视频不存在: ${args.videoId}`);
            const apiKey = normalizeGatewayKey(state.aiKey);
            if (!apiKey) throw new Error('请先在设置中配置 AI API 密钥。');
            const target = resolveAiBaseUrl('');
            if (!target) throw new Error('未配置 AI Base URL');
            const wavBytes = buildMinimalWavBytes();
            const res = await fetch(`${target}/v1/tools/asr`, {
              method: 'POST',
              headers: {
                'Content-Type': 'audio/wav',
                Authorization: `Bearer ${apiKey}`,
              },
              body: wavBytes,
            });
            if (!res.ok) {
              const errMsg = await readJsonOrTextError(res);
              throw new Error(redactSecretFromMessage(`AI ASR HTTP ${res.status}: ${errMsg}`, [apiKey]));
            }
            const json = await res.json();
            if (json?.error) throw new Error(json.error.message || 'ASR 返回错误');
            const transcript = String(json?.text || '').trim();
            if (!transcript) throw new Error('ASR 返回空逐字稿');
            item.transcript = transcript;
            item.updatedAt = new Date().toISOString();
            bump('transcribe_benchmark_video');
            return transcript;
          }
          case 'cancel_benchmark_transcribe': return true;
          case 'analyze_benchmark_structure': {
            const item = state.benchmarkVideos.find((v) => v.id === args.videoId);
            if (!item) throw new Error(`对标视频不存在: ${args.videoId}`);
            const apiKey = normalizeGatewayKey(state.aiKey);
            if (!apiKey) throw new Error('请先在设置中配置 AI API 密钥。');
            const rawTranscript = String(item.transcript || '').trim();
            const rawSummary = String(item.summaryText || '').trim();
            const rawTitle = String(item.title || '').trim();
            if (!rawTranscript && !rawSummary && !rawTitle) {
              throw new Error('请先准备对标视频逐字稿或摘要后再进行 AI 拆解。');
            }
            const transcriptChars = Array.from(rawTranscript);
            const cappedTranscript = transcriptChars.length > 12000
              ? `${transcriptChars.slice(0, 12000).join('')}\n[逐字稿已截断，以上为前 12000 字]`
              : rawTranscript;
            const sourceText = cappedTranscript || rawSummary || rawTitle;
            const target = resolveAiBaseUrl('');
            if (!target) throw new Error('未配置 AI Base URL');
            const res = await fetch(`${target}/chat/completions`, {
              method: 'POST',
              headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${apiKey}`,
              },
              body: JSON.stringify({
                model: state.aiModel,
                messages: [{
                  role: 'user',
                  content: `标题：${rawTitle}\n简介：${rawSummary}\n请按 5 模块（钩子/结构/画面/文案/可复用点）拆解以下逐字稿：\n${sourceText}`,
                }],
              }),
            });
            if (!res.ok) {
              const errMsg = await readJsonOrTextError(res);
              throw new Error(redactSecretFromMessage(`AI /chat/completions HTTP ${res.status}: ${errMsg}`, [apiKey]));
            }
            const completion = await res.json();
            if (completion?.error) {
              throw new Error(completion.error.message || 'AI 结构拆解返回错误');
            }
            const choice = completion?.choices?.[0];
            if (!choice) {
              throw new Error('AI 未返回有效 choices');
            }
            if (choice.finish_reason === 'content_filter') {
              throw new Error('AI 响应触发内容安全过滤');
            }
            const breakdown = typeof choice?.message?.content === 'string' ? choice.message.content.trim() : '';
            if (!breakdown) {
              throw new Error('AI 返回了空的结构拆解内容');
            }
            item.aiBreakdown = breakdown;
            item.updatedAt = new Date().toISOString();
            bump('analyze_benchmark_structure');
            return breakdown;
          }
          case 'ensure_cached_image': {
            const folder = String(args.folder || '').trim();
            if (!['avatars', 'workCovers', 'work_covers', 'covers/works'].includes(folder)) {
              throw new Error(`不支持的图片缓存目录：${folder}`);
            }
            const cacheKey = String(args.key || '').trim();
            if (!cacheKey) {
              throw new Error('图片缓存 key 不能为空');
            }
            const rawUrl = String(args.url || '').trim();
            if (!rawUrl) throw new Error('图片 URL 不能为空');
            if (new TextEncoder().encode(rawUrl).length > 8192 || /\s/.test(rawUrl)) {
              throw new Error('图片 URL 格式无效');
            }
            let parsed;
            try {
              parsed = new URL(rawUrl.startsWith('//') ? `https:${rawUrl}` : rawUrl);
            } catch {
              throw new Error('无效图片 URL');
            }
            if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
              throw new Error('不支持的图片协议');
            }
            if (parsed.username || parsed.password) {
              throw new Error('图片 URL 不允许包含凭据');
            }
            const normFolder = folder === 'avatars' ? 'avatars' : 'covers/works';
            const relPath = `${normFolder}/${cacheKey}.png`;
            const mediaOrigin = urls.media ? new URL(urls.media).origin : null;
            if (mediaOrigin && parsed.origin === mediaOrigin) {
              let res = await fetch(rawUrl);
              if (res.status === 403) {
                const cdnHint = String(parsed.searchParams.get('cdn') || '').toLowerCase();
                const reqRef = String(parsed.searchParams.get('requireReferer') || '').toLowerCase();
                let referer = null;
                if (cdnHint.includes('tc.qq.com') || cdnHint.includes('finder.video.qq.com') || reqRef === 'wechat') {
                  referer = 'https://channels.weixin.qq.com/';
                } else if (cdnHint.includes('tiktok') || cdnHint.includes('ibyteimg.com') || cdnHint.includes('byteoversea.com') || reqRef === 'tiktok') {
                  referer = 'https://www.tiktok.com/';
                } else if (cdnHint.includes('hdslb.com') || reqRef === 'bilibili') {
                  referer = 'https://www.bilibili.com/';
                } else if (cdnHint.includes('xhscdn') || cdnHint.includes('xiaohongshu') || cdnHint.includes('rednotecdn') || reqRef === 'xiaohongshu') {
                  referer = 'https://www.xiaohongshu.com/';
                }
                if (referer) {
                  res = await fetch(rawUrl, { headers: { 'x-inchwise-referer': referer } });
                }
              }
              if (!res.ok) {
                throw new Error(`图片缓存请求失败 HTTP ${res.status}`);
              }
              const ct = String(res.headers.get('content-type') || '').toLowerCase();
              if (!ct.startsWith('image/')) {
                throw new Error(`非法图片 Content-Type: ${ct}`);
              }
              const buf = await res.arrayBuffer();
              if (buf.byteLength === 0 || buf.byteLength > 2 * 1024 * 1024) {
                throw new Error(`图片大小超出限制: ${buf.byteLength}`);
              }
              state.cachedMedia.set(relPath, rawUrl);
              return { relativePath: relPath, playbackUrl: rawUrl };
            }
            if (parsed.protocol === 'http:') {
              parsed.protocol = 'https:';
            }
            if (parsed.protocol !== 'https:') {
              throw new Error(`image URL rejected by HTTPS/CDN allowlist: ${parsed.protocol}`);
            }
            const ALLOWED_CDN = [
              'hdslb.com', 'ytimg.com', 'ggpht.com', 'googleusercontent.com',
              'douyinpic.com', 'douyincdn.com', 'byteimg.com',
              'xhscdn.com', 'xhscdn.net', 'xiaohongshu.com', 'rednotecdn.com',
              'qpic.cn', 'qlogo.cn', 'finder.video.qq.com', 'tc.qq.com',
              'tiktokcdn.com', 'tiktokcdn-us.com', 'tiktokcdn-eu.com', 'tiktokcdn-in.com',
              'tiktokcdn-sg.com', 'tiktokcdn-ap.com', 'tiktokv.com', 'tiktokv.eu',
              'tiktokv.us', 'tiktok.com', 'musical.ly', 'muscdn.com',
              'ibytedtos.com', 'ibyteimg.com', 'byteoversea.com', 'ttwstatic.com',
            ];
            const host = parsed.hostname.toLowerCase().replace(/\.$/, '');
            const portAllowed = !parsed.port || parsed.port === '443';
            const cdnAllowed = ALLOWED_CDN.some((d) => host === d || host.endsWith(`.${d}`));
            if (!portAllowed || !cdnAllowed) {
              throw new Error(`image URL rejected by HTTPS/CDN allowlist: ${host}`);
            }
            const upgradedUrl = parsed.toString();
            state.cachedMedia.set(relPath, upgradedUrl);
            return { relativePath: relPath, playbackUrl: upgradedUrl };
          }
          case 'parse_benchmark_video_link': {
            const raw = String(args.input || '');
            if (new TextEncoder().encode(raw).length > 8192) {
              throw new Error('分享文案太长，请只粘贴作品链接。');
            }
            const urlMatches = raw.match(/https?:\/\/[^\s<>\u3000-\u303F，。！？；：“”‘’「」『』【】《》()（）\[\]"]+/gi) || [];
            const parseSingle = (rawUrl) => {
              const trimmed = rawUrl.replace(/[.,;!]+$/, '');
              if (trimmed.length > 8192) return null;
              let parsed;
              try { parsed = new URL(trimmed); } catch { return null; }
              if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return null;
              if (parsed.username || parsed.password || parsed.port) return null;
              const host = parsed.hostname.toLowerCase();
              if (!host) return null;
              parsed.protocol = 'https:';
              const normUrl = parsed.toString();
              const pathname = parsed.pathname;
              const nonEmptyPath = Boolean(pathname && pathname !== '/');
              const isDom = (d) => host === d || host.endsWith(`.${d}`);

              if (host === 'v.douyin.com' && nonEmptyPath) return { url: normUrl, platform: 'douyin', canonicalId: null };
              if (isDom('douyin.com')) {
                const m = /^\/(?:video|note)\/([0-9]+)(?:\/|$)/i.exec(pathname);
                if (m) return { url: normUrl, platform: 'douyin', canonicalId: m[1] };
                const modalId = parsed.searchParams.get('modal_id');
                if (modalId && /^\d+$/.test(modalId)) return { url: normUrl, platform: 'douyin', canonicalId: modalId };
              }
              if (isDom('iesdouyin.com')) {
                const m = /^\/share\/video\/([0-9]+)(?:\/|$)/i.exec(pathname);
                if (m) return { url: normUrl, platform: 'douyin', canonicalId: m[1] };
              }
              if ((host === 'b23.tv' || host === 'bili2233.cn') && nonEmptyPath) {
                return { url: normUrl, platform: 'bilibili', canonicalId: null };
              }
              if (isDom('bilibili.com')) {
                const m = /^\/video\/(BV[A-Za-z0-9]+|av[0-9]+)(?:\/|$)/i.exec(pathname);
                if (m) return { url: normUrl, platform: 'bilibili', canonicalId: m[1] };
              }
              if ((host === 'xhslink.com' || host === 'xhslink.cn') && nonEmptyPath) {
                return { url: normUrl, platform: 'xiaohongshu', canonicalId: null };
              }
              if (isDom('xiaohongshu.com')) {
                const m = /^\/explore\/([^/?#]+)(?:\/|$)/i.exec(pathname)
                  || /^\/discovery\/item\/([^/?#]+)(?:\/|$)/i.exec(pathname)
                  || /^\/user\/profile\/[^/?#]+\/([^/?#]+)(?:\/|$)/i.exec(pathname);
                if (m) return { url: normUrl, platform: 'xiaohongshu', canonicalId: m[1] };
              }
              if (host === 'youtu.be') {
                const m = /^\/([A-Za-z0-9_-]{1,64})(?:\/|$)/.exec(pathname);
                if (m) return { url: normUrl, platform: 'youTube', canonicalId: m[1] };
              }
              if (isDom('youtube.com')) {
                if (pathname === '/watch') {
                  const v = parsed.searchParams.get('v');
                  if (v && /^[A-Za-z0-9_-]{1,64}$/.test(v)) return { url: normUrl, platform: 'youTube', canonicalId: v };
                }
                const m = /^\/(?:shorts|live)\/([A-Za-z0-9_-]{1,64})(?:\/|$)/i.exec(pathname);
                if (m) return { url: normUrl, platform: 'youTube', canonicalId: m[1] };
              }
              if ((host === 'vm.tiktok.com' || host === 'vt.tiktok.com') && nonEmptyPath) {
                return { url: normUrl, platform: 'tikTok', canonicalId: null };
              }
              if (isDom('tiktok.com')) {
                const m = /^\/@[^/?#]+\/video\/([0-9]+)(?:\/|$)/i.exec(pathname)
                  || /^\/video\/([0-9]+)(?:\/|$)/i.exec(pathname);
                if (m) return { url: normUrl, platform: 'tikTok', canonicalId: m[1] };
                if (pathname.toLowerCase().startsWith('/t/') && nonEmptyPath) return { url: normUrl, platform: 'tikTok', canonicalId: null };
              }
              if (host === 'weixin.qq.com') {
                const m = /^\/sph\/([^/?#]+)(?:\/|$)/i.exec(pathname);
                if (m) return { url: normUrl, platform: 'weChatChannels', canonicalId: m[1] };
              }
              return null;
            };
            const candidates = urlMatches.map(parseSingle).filter(Boolean);
            if (candidates.length === 0) {
              throw new Error('未识别到受支持的视频链接（支持抖音、TikTok、B站、小红书、YouTube、视频号）。');
            }
            const identities = new Set(candidates.map((c) => `${c.platform}|${c.canonicalId || c.url}`));
            if (identities.size !== 1) {
              throw new Error('一次只添加一个视频，请保留要学习的那条链接。');
            }
            return candidates[0];
          }
          case 'download_benchmark_video': {
            const item = state.benchmarkVideos.find((v) => v.id === args.videoId);
            if (!item) throw new Error(`对标视频不存在: ${args.videoId}`);
            const isPrivateHost = (hostname) => {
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
            };
            const mediaBase = urls.media ? String(urls.media).replace(/\/+$/, '') : '';
            const mediaOrigin = mediaBase ? new URL(mediaBase).origin : null;
            const srcRaw = String(item.sourceUrl || '').trim();
            let parsedSrc;
            try {
              parsedSrc = new URL(srcRaw);
            } catch {
              item.downloadState = 'failed';
              item.downloadError = '无效的视频下载链接';
              emit('media://download-progress', { videoId: item.id, fraction: null, stageText: '下载失败', state: 'failed', error: item.downloadError });
              bump('download_benchmark_video');
              throw new Error(item.downloadError);
            }
            if ((parsedSrc.protocol !== 'http:' && parsedSrc.protocol !== 'https:') || parsedSrc.username || parsedSrc.password) {
              item.downloadState = 'failed';
              item.downloadError = 'SSRF_BLOCKED_SCHEME_OR_CRED';
              emit('media://download-progress', { videoId: item.id, fraction: null, stageText: '下载失败', state: 'failed', error: item.downloadError });
              bump('download_benchmark_video');
              throw new Error(item.downloadError);
            }
            const hitsMediaMock = Boolean(mediaOrigin && parsedSrc.origin === mediaOrigin);
            if (!hitsMediaMock && isPrivateHost(parsedSrc.hostname)) {
              item.downloadState = 'failed';
              item.downloadError = `SSRF_BLOCKED_HOST:${parsedSrc.hostname}`;
              emit('media://download-progress', { videoId: item.id, fraction: null, stageText: '下载失败', state: 'failed', error: item.downloadError });
              bump('download_benchmark_video');
              throw new Error(item.downloadError);
            }

            emit('media://download-progress', {
              videoId: item.id,
              fraction: 0.2,
              stageText: '正在下载对标视频…',
              state: 'downloading',
              error: null,
            });

            if (mediaBase) {
              const targetUrl = hitsMediaMock
                ? srcRaw
                : `${mediaBase}/video/${encodeURIComponent(item.canonicalId || item.id)}.mp4`;
              try {
                let currentUrl = targetUrl;
                let res = null;
                for (let hop = 0; hop <= 5; hop += 1) {
                  res = await fetch(currentUrl, { redirect: 'manual' });
                  if (res.status >= 300 && res.status < 400) {
                    const loc = res.headers.get('location');
                    if (!loc) throw new Error('重定向缺少 Location');
                    const nextParsed = new URL(loc, currentUrl);
                    if (isPrivateHost(nextParsed.hostname)) {
                      throw new Error(`SSRF_BLOCKED_REDIRECT:${nextParsed.hostname}`);
                    }
                    currentUrl = nextParsed.toString();
                    continue;
                  }
                  break;
                }
                if (!res || !res.ok) throw new Error(`下载视频失败 HTTP ${res ? res.status : 502}`);
                const ct = String(res.headers.get('content-type') || '').toLowerCase();
                if (!ct.startsWith('video/') && !ct.includes('octet-stream')) {
                  throw new Error(`非法的视频响应类型: ${ct || 'unknown'}`);
                }
                const cl = Number(res.headers.get('content-length') || 0);
                if (cl > 500 * 1024 * 1024) {
                  throw new Error('视频文件超过 500 MiB 上限');
                }
                const buf = await res.arrayBuffer();
                item.downloadState = 'ready';
                item.downloadError = null;
                item.localVideoFilename = `${item.id}.mp4`;
                item.fileSizeBytes = buf.byteLength;
                item.playbackUrl = currentUrl;
                state.cachedMedia.set(item.localVideoFilename, currentUrl);
                emit('media://download-progress', {
                  videoId: item.id,
                  fraction: 1,
                  stageText: '下载完成',
                  state: 'ready',
                  error: null,
                });
                bump('download_benchmark_video');
                return clone(item);
              } catch (err) {
                item.downloadState = 'failed';
                item.downloadError = err?.message || String(err);
                emit('media://download-progress', {
                  videoId: item.id,
                  fraction: null,
                  stageText: '下载失败',
                  state: 'failed',
                  error: item.downloadError,
                });
                bump('download_benchmark_video');
                throw err;
              }
            }
            item.downloadState = 'ready';
            item.downloadError = null;
            item.localVideoFilename = `${item.id}.mp4`;
            item.playbackUrl = `/__e2e_media__/${item.id}.mp4`;
            state.cachedMedia.set(item.localVideoFilename, item.playbackUrl);
            emit('media://download-progress', {
              videoId: item.id,
              fraction: 1,
              stageText: '下载完成',
              state: 'ready',
              error: null,
            });
            bump('download_benchmark_video');
            return clone(item);
          }
          case 'cancel_benchmark_download': return true;
          case 'get_media_playback_url': {
            const rel = String(args.relativePath || '').trim();
            if (!rel) return '';
            if (state.cachedMedia.has(rel)) return state.cachedMedia.get(rel);
            const matchedVideo = state.benchmarkVideos.find((v) => v.localVideoFilename === rel);
            if (matchedVideo?.playbackUrl) return matchedVideo.playbackUrl;
            const mediaBase = urls.media ? String(urls.media).replace(/\/+$/, '') : '';
            if (mediaBase) return `${mediaBase}/video/${encodeURIComponent(rel)}`;
            return `/__e2e_media__/${encodeURIComponent(rel)}`;
          }
          case 'get_scheduler_status': return clone(state.scheduler);
          case 'update_scheduler_settings': {
            state.scheduler = { ...state.scheduler, ...(args.settings || {}) };
            return clone(state.scheduler);
          }
          case 'trigger_daily_refresh': {
            return {
              day: localCivilDateKey(0),
              attempts: 1,
              lastAttempt: new Date().toISOString(),
              followersDone: true,
              worksDone: true,
              benchmarksDone: true,
              failed: false,
              note: '已触发每日刷新',
            };
          }
          case 'check_local_environment': {
            const tools = clone(state.localEnvTools);
            return {
              platform: 'macos',
              readyCount: tools.filter((t) => t.status === 'ready').length,
              totalCount: tools.length,
              tools,
            };
          }
          case 'set_tray_visible': {
            const vis = Boolean(args.visible);
            window.__INCHWISE_TRAY_HIDDEN__ = !vis;
            if (typeof document !== 'undefined' && document.documentElement) {
              document.documentElement.dataset.trayVisible = vis ? 'true' : 'false';
            }
            return vis;
          }
          case 'show_main_window': {
            window.__INCHWISE_SHOW_MAIN_COUNT__ += 1;
            return;
          }
          case 'open_account_from_tray': {
            window.__INCHWISE_TRAY_NAV_EVENT__ = {
              brand: args.brand ?? null,
              platform: args.platform ?? null,
              accountId: args.accountId ?? null,
            };
            window.__INCHWISE_TRAY_HIDDEN__ = true;
            if (typeof document !== 'undefined' && document.documentElement) {
              document.documentElement.dataset.trayVisible = 'false';
            }
            return;
          }
          case 'hide_tray_card': {
            window.__INCHWISE_TRAY_HIDDEN__ = true;
            if (typeof document !== 'undefined' && document.documentElement) {
              document.documentElement.dataset.trayVisible = 'false';
            }
            return;
          }
          default:
            throw new Error(`Unsupported mock IPC command: ${cmd}`);
        }
      },
    };

    let widgetRunning = false;
    window.__INCHWISE_MOCK_SIDECAR__ = {
      async doctor(input) {
        const brand = (input?.brand || '').trim() || '默认品牌';
        return { ok: true, brand, summary: `[${brand}] B站：已登录\n视频号：已登录`, lines: [`[${brand}]`, 'B站：已登录'], exitCode: 0, rawOutput: 'ok' };
      },
      async login(input) {
        const brand = (input?.brand || '').trim() || '默认品牌';
        return { ok: true, brand, message: `已在品牌「${brand}」专用 Chrome 打开登录页`, exitCode: 0 };
      },
      async collect() {
        return { ok: true, summary: '采集完成', updatedDays: 1, pendingDays: 0, keptDays: 0, problems: [], inboxImported: 0, revision: state.revision, rawOutput: '{}' };
      },
      async fetchComments() {
        return { ok: true, summary: '评论拉取完成', files: 1, comments: 4, truncated: 0, errors: [], rawOutput: '{}' };
      },
      async widgetStatus() {
        return {
          running: widgetRunning, port: 8787, baseUrl: 'http://127.0.0.1:8787',
          maskedToken: 'mock...7890', tokenConfigured: true, sidecarReady: true,
          nodeReady: true, nodeVersion: 'v22.14.0', browserReady: true,
          browserName: 'Google Chrome', configPath: 'sidecar/config.json', lastMessage: null,
        };
      },
      async widgetControl(input) {
        const action = input?.action || 'start';
        if (action === 'start') widgetRunning = true;
        else if (action === 'stop') widgetRunning = false;
        const status = await this.widgetStatus();
        return {
          running: status.running,
          message: action === 'stop' ? '已停止只读小组件网关' : '已启动只读小组件网关',
          installUrl: action === 'copyInstallUrl' ? 'http://127.0.0.1:8787/widget?t=mock_readonly_token' : null,
          status,
        };
      },
    };
  }, { initialSeed: resolvedSeed, urls: baseUrls, lsEntries: localStorage });
}
