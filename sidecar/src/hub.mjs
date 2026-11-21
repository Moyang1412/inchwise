#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { ALL_PLATFORMS, LOGIN_PAGES, SLUG_TO_CN, loadConfig, resolveBrandProfile, sameBrowser } from './config.mjs';
import { LOCKED_STATES, STATE_CN, openSidecarDB } from './db.mjs';
import { ChromeDriver, sleep } from './driver.mjs';
import { douyinTopics, igExisting, xExisting, ytRows } from './checks.mjs';
import { createNotifier } from './feishu.mjs';
import { accountPlatforms, fetchCutLoomAccounts, resolveTargetBrand } from './cutloom-bridge.mjs';

const stripPct = (s) => String(s || '').replace(/ *\d+%/, '');
const mapPluginStatus = (s) => (
  s === '待你发布' || s === '已填写' ? 'filled'
    : s === '异常' || s === '上传超时' ? 'failed'
      : s === '未登录' ? 'not_logged_in'
        : s === '已停止' ? 'stopped'
          : s === '跳过' ? 'skipped'
            : 'running'
);

export function loadBundle(dir) {
  const full = path.resolve(dir);
  const p = path.join(full, 'publish.json');
  if (!fs.existsSync(p)) throw new Error(`${full} 里缺少 publish.json`);
  const data = JSON.parse(fs.readFileSync(p, 'utf8'));
  return { absDir: full, data };
}

export async function validateBundleWithPlugin(bundleDir, pluginDir, overrideFn) {
  if (overrideFn) return overrideFn(bundleDir);
  const validatorScript = path.join(pluginDir, 'tools/validate.mjs');
  if (fs.existsSync(validatorScript)) {
    execFileSync('node', [validatorScript, bundleDir], { stdio: 'pipe' });
    return { ok: true };
  }
  const bundleLib = path.join(pluginDir, 'lib/bundle.js');
  if (fs.existsSync(bundleLib)) {
    const { validate } = await import(pathToFileURL(bundleLib).href);
    const data = JSON.parse(fs.readFileSync(path.join(bundleDir, 'publish.json'), 'utf8'));
    const res = validate(data);
    if (res.errors?.length) throw new Error(res.errors.join('；'));
    return res;
  }
  return { ok: true, skippedPluginValidator: true };
}

export function createHub({ config = loadConfig(), db = openSidecarDB(), createDriver, notify, validateFn, fetchAccounts } = {}) {
  const sendNote = notify || createNotifier(config);
  const drvFactory = createDriver || ((profileCfg) => new ChromeDriver(config, profileCfg));
  const loadAccounts = fetchAccounts || (() => fetchCutLoomAccounts(config));

  /// The platforms a brand's browser is for: the ones it has accounts on in 积微 (`only` narrows it further). When
  /// 积微 can't be read at all, every platform, as before, so logging in never waits on it.
  function accountScope(profile, { targetBrand = null, only = null } = {}) {
    let platforms = ALL_PLATFORMS;
    let accountBrand = targetBrand || profile.brand;
    let known = false;
    try {
      const accounts = loadAccounts();
      accountBrand = targetBrand || resolveTargetBrand(accounts, profile.brand) || profile.brand;
      platforms = accountPlatforms(accounts, accountBrand);
      known = true;
    } catch {}
    if (only) platforms = platforms.filter((id) => only.includes(id));
    return { platforms, accountBrand, known };
  }

  const noAccountsText = (scope) => `积微里「${scope.accountBrand}」还没有添加浏览器助手能打开的平台账号（${ALL_PLATFORMS.map((id) => SLUG_TO_CN[id]).join('、')}），先在「账号」页添加`;

  function statusTable(eid) {
    return db.getTasks(eid)
      .map((t) => `${SLUG_TO_CN[t.platform] || t.platform}：${STATE_CN[t.state] || t.state}${t.detail ? `（${t.detail.slice(0, 80)}）` : ''}${t.url ? ` ${t.url}` : ''}`)
      .join('\n');
  }

  function scheduleForPlatform(pj, slug) {
    return pj.x_cutloom?.platformSchedules?.[slug] || pj.platforms?.[slug]?.scheduleAt || pj.schedule || '';
  }

  async function finalizePlatformResult(ep, pj, id, res, drv, brand) {
    if (res.state !== 'filled') return;
    const p = pj.platforms?.[id] || {};
    const sched = scheduleForPlatform(pj, id);

    // Always capture screenshot proof before awaiting user action
    try {
      const archiveDir = path.join(ep.dir, '发布档案');
      fs.mkdirSync(archiveDir, { recursive: true });
      const buf = await drv.screenshot(res.tabId);
      if (buf?.length) fs.writeFileSync(path.join(archiveDir, `${id}.jpg`), buf);
    } catch (e) {
      db.log(ep.id, id, 'screenshot-error', e.message);
    }

    // Douyin topic tag verification
    if (id === 'douyin' && Array.isArray(p.topics) && p.topics.length) {
      const got = await douyinTopics(drv, res.tabId).catch(() => []);
      if (got.length !== p.topics.length) {
        db.setTask(ep.id, id, 'awaiting_user', `话题只识别了 ${got.length}/${p.topics.length} 个，请手动补齐后发布`);
        await sendNote(`👉 ${ep.name}\n${SLUG_TO_CN[id]}：待你点发布（话题识别 ${got.length}/${p.topics.length}）`, { brand });
        return;
      }
    }

    // Human-in-the-loop boundary: ALL 7 platforms ALWAYS stop at awaiting_user (ZERO auto-submit!)
    const detail = sched ? `已设或核对定时 ${sched.replace('T', ' ').slice(0, 16)}，请人工确认并点最终发布` : '所有字段已填好，请人工确认并点最终发布';
    db.setTask(ep.id, id, 'awaiting_user', detail, { tabId: res.tabId });
    await sendNote(`👉 ${ep.name}\n${SLUG_TO_CN[id]}：待你点发布（${detail}）`, { brand });
  }

  async function run({ bundleDir, brand: brandArg, only = null, force = false } = {}) {
    await validateBundleWithPlugin(path.resolve(bundleDir), config.pluginDir, validateFn);
    const proj = loadBundle(bundleDir);
    const pj = proj.data;
    const resolvedBrand = brandArg || pj.x_cutloom?.brand || pj.brand || config.defaultBrand;
    const profile = resolveBrandProfile(resolvedBrand, config);

    const leaseOwner = `run:${process.pid}:${Date.now()}`;
    if (!db.acquireLease(profile.key, leaseOwner)) {
      throw new Error(`品牌「${profile.brand}」（端口 ${profile.chromePort}）正有另一条发布任务占用 Chrome Profile`);
    }

    let drv = null;
    try {
      // One work can go out under more than one brand, and each brand's 填表 progress is its own: keyed by the work
      // alone, running 乙 after 甲 rewrote the episode's brand to 乙 and then skipped 乙's platforms as 甲's locked
      // tasks. The first brand keeps the plain id (older databases stay valid); another brand gets `id@brandKey`.
      const baseId = pj.id || path.basename(proj.absDir);
      const existing = db.getEpisode(baseId);
      const ep = {
        id: existing && existing.brand && !sameBrowser(existing.brand, profile, config) ? `${baseId}@${profile.key}` : baseId,
        episode: pj.episode ?? pj.x_cutloom?.issueCode ?? null,
        name: pj.name || pj.id,
        brand: profile.brand,
        dir: proj.absDir,
        schedule: pj.schedule || null,
      };
      db.upsertEpisode(ep);

      const allConfigured = Object.keys(pj.platforms || {});
      for (const id of allConfigured) {
        if (pj.platforms[id]?.skip) {
          db.setTask(ep.id, id, 'skipped', String(pj.platforms[id].skip));
        }
      }

      let todo = allConfigured.filter((id) => !pj.platforms[id]?.skip && (!only || only.includes(id)));

      // Dedupe 1: Already locked locally
      const locked = todo.filter((id) => LOCKED_STATES.includes((db.getTask(ep.id, id) || {}).state));
      if (locked.length && !force) {
        todo = todo.filter((id) => !locked.includes(id));
      }
      if (!todo.length) {
        return { episodeId: ep.id, brand: profile.brand, profile, todo: [], skipped: locked, summary: statusTable(ep.id) };
      }

      drv = drvFactory({ ...profile, chromeBin: config.chromeBin });
      await drv.ensure();

      // Dedupe 2: Pre-check platform portals for existing items (never auto-submits)
      if (todo.includes('x') && pj.platforms.x?.text) {
        const ex = await xExisting(drv, pj.platforms.x.text).catch(() => null);
        if (ex) {
          db.setTask(ep.id, 'x', ex.state, ex.detail || '', { url: ex.url });
          todo = todo.filter((i) => i !== 'x');
        }
      }
      if (todo.includes('youtube') && pj.platforms.youtube?.title) {
        const rows = await ytRows(drv, pj.platforms.youtube.title).catch(() => null);
        if (rows?.length) {
          const url = (rows[0].match(/https:\S+/) || [])[0];
          const done = rows.length === 1 && /已安排|定时|首播|公开/.test(rows[0]) && !/草稿|待处理/.test(rows[0]);
          db.setTask(ep.id, 'youtube', done ? (/已安排|定时|首播/.test(rows[0]) ? 'scheduled' : 'published') : 'awaiting_user', rows.join('；'), { url });
          todo = todo.filter((i) => i !== 'youtube');
        }
      }
      if (todo.includes('instagram') && pj.platforms.instagram?.caption) {
        const ex = await igExisting(drv, pj.platforms.instagram.caption, scheduleForPlatform(pj, 'instagram')).catch(() => null);
        if (ex) {
          db.setTask(ep.id, 'instagram', ex.count > 1 ? 'awaiting_user' : ex.state, ex.detail || '', { url: ex.url });
          todo = todo.filter((i) => i !== 'instagram');
        }
      }

      if (!todo.length) {
        return { episodeId: ep.id, brand: profile.brand, profile, todo: [], summary: statusTable(ep.id) };
      }

      for (const id of todo) db.setTask(ep.id, id, 'pending', '');
      const loginStatus = await drv.checkLogin(todo).catch(() => ({}));
      const loggedOut = todo.filter((id) => loginStatus[id] && !loginStatus[id].ok);
      if (loggedOut.length) {
        await sendNote(
          `🔑 ${ep.name}\n这些平台尚未登录：${loggedOut.map((i) => SLUG_TO_CN[i]).join('、')}\n请在品牌「${profile.brand}」Chrome 窗口（端口 ${profile.chromePort}）扫码`,
          { brand: profile.brand }
        );
      }

      await sendNote(`🚀 开始半自动填表：${ep.name}\n品牌：${profile.brand}（端口 ${profile.chromePort}）\n目标：${todo.map((i) => SLUG_TO_CN[i]).join('、')}（全部填好后停在待你点发布）`, { brand: profile.brand });

      const batchResults = {};
      for (const rawBatch of config.batches) {
        const batch = rawBatch.filter((id) => todo.includes(id));
        if (!batch.length) continue;
        const states = await drv.runBatch({ absDir: proj.absDir, dir: path.basename(proj.absDir), data: pj }, batch, (st) => {
          const state = mapPluginStatus(st.status);
          const tail = (st.logs || []).filter((l) => l.kind === 'err').slice(-1)[0];
          const detail = state === 'running' ? stripPct(st.status) : (state === 'filled' ? '' : (tail ? tail.msg : st.status));
          batchResults[st.id] = { state, tabId: st.tabId, logs: st.logs || [] };
          if (db.setTask(ep.id, st.id, state, detail, { tabId: st.tabId })) {
            db.log(ep.id, st.id, 'state', `${st.status} ${detail}`);
            if (state === 'failed' || state === 'not_logged_in') {
              sendNote(`❌ ${ep.name}\n${SLUG_TO_CN[st.id]}：${STATE_CN[state]}（${detail}）`, { brand: profile.brand });
            }
          }
        });
        for (const st of states || []) {
          if (st?.id && !batchResults[st.id]) {
            batchResults[st.id] = { state: mapPluginStatus(st.status), tabId: st.tabId, logs: st.logs || [] };
          }
        }
      }

      for (const id of todo) {
        if (batchResults[id]) {
          await finalizePlatformResult(ep, pj, id, batchResults[id], drv, profile.brand);
        }
      }

      await sendNote(`📋 ${ep.name} 本轮填表完成\n${statusTable(ep.id)}`, { brand: profile.brand });
      return { episodeId: ep.id, brand: profile.brand, profile, results: batchResults, tasks: db.getTasks(ep.id), summary: statusTable(ep.id) };
    } finally {
      if (drv) await drv.close().catch(() => {});
      db.releaseLease(profile.key, leaseOwner);
    }
  }

  async function sync({ episodeId, only = null, quiet = false } = {}) {
    const ep = db.getEpisode(episodeId);
    if (!ep) throw new Error(`找不到期次：${episodeId}`);
    const { data: pj } = loadBundle(ep.dir);
    const profile = resolveBrandProfile(ep.brand || pj.x_cutloom?.brand || config.defaultBrand, config);
    const drv = drvFactory({ ...profile, chromeBin: config.chromeBin });

    try {
      await drv.ensure();
      const ids = (only || Object.keys(pj.platforms || {})).filter((id) => pj.platforms[id] && !pj.platforms[id].skip);
      const before = statusTable(ep.id);
      const linksResult = await drv.links({ absDir: ep.dir, dir: path.basename(ep.dir), data: pj }, ids);
      const driftAlerts = [];

      for (const [id, v] of Object.entries(linksResult || {})) {
        const state = /定时|审核|转码/.test(v.status || '')
          ? 'scheduled'
          : (v.url || /已发布|已上线/.test(v.status || '')) ? 'published' : null;
        db.log(ep.id, id, 'links', JSON.stringify(v));
        if (state) {
          db.setTask(ep.id, id, state, [v.status, v.note].filter(Boolean).join('，'), { url: v.url || undefined });
        }

        const expectedSched = scheduleForPlatform(pj, id);
        if (state === 'scheduled' && expectedSched && v.time) {
          let actualMs = typeof v.time === 'number' ? v.time : NaN;
          if (typeof v.time === 'string') {
            const isoAttempt = Date.parse(v.time);
            if (!Number.isNaN(isoAttempt) && /T/.test(v.time)) {
              actualMs = isoAttempt;
            } else {
              const m = v.time.match(/(\d{4})\D+(\d{1,2})\D+(\d{1,2})\D+(\d{1,2}):(\d{2})/);
              if (m) {
                actualMs = Date.parse(`${m[1]}-${m[2].padStart(2, '0')}-${m[3].padStart(2, '0')}T${m[4].padStart(2, '0')}:${m[5]}:00+08:00`);
              }
            }
          }
          const expectedMs = Date.parse(expectedSched);
          if (!Number.isNaN(actualMs) && !Number.isNaN(expectedMs) && Math.abs(actualMs - expectedMs) > 60000) {
            const throttleKey = `timewarn:${ep.id}:${id}`;
            const prevWarn = Number(db.getMeta(throttleKey) || 0);
            if (Date.now() - prevWarn > 60 * 60000) {
              db.setMeta(throttleKey, Date.now());
              const msg = `⚠️ ${ep.name}\n${SLUG_TO_CN[id] || id} 后台定时与计划偏差超过 60s（后台 ${new Date(actualMs + 8 * 3600e3).toISOString().slice(0, 16).replace('T', ' ')} vs 计划 ${expectedSched.slice(0, 16).replace('T', ' ')}），请尽快检查后台修改`;
              driftAlerts.push({ platform: id, message: msg });
              await sendNote(msg, { brand: profile.brand });
            }
          }
        }
      }

      const now = statusTable(ep.id);
      if (!quiet || now !== before) {
        await sendNote(`🔗 ${ep.name} 链接与状态更新\n${now}`, { brand: profile.brand });
      }
      return { episodeId: ep.id, brand: profile.brand, changed: now !== before, driftAlerts, tasks: db.getTasks(ep.id), summary: now };
    } finally {
      await drv.close().catch(() => {});
    }
  }

  async function doctor({ brand, targetBrand = null, only = null, notify: shouldNotify = false } = {}) {
    const profile = resolveBrandProfile(brand, config);
    const scope = accountScope(profile, { targetBrand, only });
    if (!scope.known) {
      // Without 积微's accounts every platform would be checked, and the ones this brand doesn't use would raise
      // login alerts for nothing.
      const text = '没读到积微的账号列表，这次没有检查登录（打开积微后再试）。';
      console.log(`[${profile.brand}:${profile.chromePort}]\n${text}`);
      return { brand: profile.brand, profile, ok: false, bad: [], lines: [text], platforms: [], accountsUnknown: true };
    }
    if (!scope.platforms.length) {
      const text = `${noAccountsText(scope)}，没有检查登录。`;
      console.log(`[${profile.brand}:${profile.chromePort}]\n${text}`);
      return { brand: profile.brand, profile, ok: true, bad: [], lines: [text], platforms: [] };
    }
    const drv = drvFactory({ ...profile, chromeBin: config.chromeBin });
    try {
      await drv.ensure();
      const res = await drv.checkLogin(scope.platforms);
      const lines = scope.platforms.map((id) => `${SLUG_TO_CN[id]}：${res[id]?.ok ? '✅ 已登录' : `❌ ${res[id]?.reason || '未登录'}`}`);
      const bad = scope.platforms.filter((id) => !res[id]?.ok);
      console.log(`[${profile.brand}:${profile.chromePort}]\n${lines.join('\n')}`);
      if (shouldNotify || bad.length) {
        await sendNote(`🩺 登录体检（${profile.brand} · 端口 ${profile.chromePort}）\n${lines.join('\n')}`, { brand: profile.brand });
      }
      return { brand: profile.brand, profile, ok: bad.length === 0, bad, lines, platforms: scope.platforms };
    } finally {
      await drv.close().catch(() => {});
    }
  }

  async function login({ brand, targetBrand = null, only = null } = {}) {
    const profile = resolveBrandProfile(brand, config);
    const scope = accountScope(profile, { targetBrand, only });
    const result = { brand: profile.brand, chromePort: profile.chromePort, userDataDir: profile.userDataDir, platforms: scope.platforms };
    if (!scope.platforms.length) {
      console.log(`${noAccountsText(scope)}，没有打开登录页。`);
      return result;
    }
    const drv = drvFactory({ ...profile, chromeBin: config.chromeBin });
    await drv.openForLogin(scope.platforms.map((id) => LOGIN_PAGES[id]));
    const names = scope.platforms.map((id) => SLUG_TO_CN[id]).join('、');
    console.log(`已在品牌「${profile.brand}」专用 Chrome（端口 ${profile.chromePort}）打开 ${names} 的登录页，只开积微里录入了账号的平台`);
    await drv.close();
    return result;
  }

  return { run, sync, doctor, login, db, config, sleep };
}

async function main() {
  const args = process.argv.slice(2);
  const cmd = args[0];
  const opt = (k) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : null; };

  const cfg = loadConfig();
  const db = openSidecarDB();
  const hub = createHub({ config: cfg, db });

  try {
    if (cmd === 'doctor') {
      await hub.doctor({ brand: opt('--brand'), targetBrand: opt('--target-brand'), only: opt('--only') ? opt('--only').split(',') : null, notify: args.includes('--notify') });
    } else if (cmd === 'login') {
      await hub.login({ brand: opt('--brand'), targetBrand: opt('--target-brand'), only: opt('--only') ? opt('--only').split(',') : null });
    } else if (cmd === 'run') {
      const dir = args[1];
      if (!dir) throw new Error('用法：hub run <publishBundleDir> [--brand 品牌] [--only a,b] [--force]');
      const out = await hub.run({
        bundleDir: dir,
        brand: opt('--brand'),
        only: opt('--only') ? opt('--only').split(',') : null,
        force: args.includes('--force'),
      });
      console.log(out.summary);
    } else if (cmd === 'sync') {
      const eid = args[1];
      if (!eid) throw new Error('用法：hub sync <episodeId> [--only a,b]');
      // The work under every brand it was filled for (see run: `id@brandKey`).
      const ids = [eid, ...db.episodes().map((e) => e.id).filter((id) => id.startsWith(`${eid}@`))];
      for (const episodeId of ids) {
        if (!db.getEpisode(episodeId) && episodeId !== eid) continue;
        const out = await hub.sync({ episodeId, only: opt('--only') ? opt('--only').split(',') : null });
        console.log(out.summary);
      }
    } else if (cmd === 'status') {
      const list = args[1]
        ? [db.getEpisode(args[1]), ...db.episodes().filter((e) => e.id.startsWith(`${args[1]}@`))].filter(Boolean)
        : db.episodes().slice(0, 10);
      for (const ep of list) {
        console.log(`\n【${ep.id}｜${ep.brand}】${ep.name}\n` + db.getTasks(ep.id).map((t) => `  ${SLUG_TO_CN[t.platform] || t.platform}: ${STATE_CN[t.state] || t.state} ${t.detail || ''}`).join('\n'));
      }
      if (!list.length) console.log('Sidecar 暂无运行记录');
    } else if (cmd === 'collect') {
      // The app stops a run that takes too long: quit the Chrome this run started on the way out.
      const { killLaunchedChrome } = await import('./chrome-shim.mjs');
      const { runAbortCleanups } = await import('./abort.mjs');
      for (const signal of ['SIGTERM', 'SIGINT']) {
        process.once(signal, () => { runAbortCleanups().finally(() => { killLaunchedChrome(); process.exit(143); }); });
      }
      const { collectAll } = await import('./collectors.mjs').catch(() => ({ collectAll: null }));
      if (!collectAll) throw new Error('collectors 模块尚未初始化');
      const res = await collectAll({ config: cfg, db, brand: opt('--brand'), targetBrand: opt('--target-brand') });
      console.log(JSON.stringify(res, null, 2));
    } else if (cmd === 'comments') {
      const { killLaunchedChrome } = await import('./chrome-shim.mjs');
      const { runAbortCleanups } = await import('./abort.mjs');
      for (const signal of ['SIGTERM', 'SIGINT']) {
        process.once(signal, () => { runAbortCleanups().finally(() => { killLaunchedChrome(); process.exit(143); }); });
      }
      const { collectComments } = await import('./comments.mjs');
      const brands = opt('--brand') ? [opt('--brand')] : Object.keys(cfg.profiles);
      const out = {};
      for (const b of brands) {
        out[b] = await collectComments({
          config: cfg, db, brand: b, targetBrand: opt('--brand') ? opt('--target-brand') : null,
          work: opt('--work'), only: opt('--only') ? opt('--only').split(',') : null,
        });
      }
      console.log(JSON.stringify(out, null, 2));
      // Nothing written anywhere and something failed: say so in the exit status too, not only in the JSON.
      const platforms = Object.values(out).flatMap((r) => Object.values(r.platforms || {}));
      if (platforms.every((p) => !p.files) && platforms.some((p) => p.errors?.length)) process.exitCode = 2;
    } else if (cmd === 'web' || cmd === 'widget-preview') {
      const { startWidgetServer, fetchCutLoomWidgetSummary } = await import('./widget-server.mjs').catch(() => ({}));
      if (cmd === 'widget-preview') {
        console.log(JSON.stringify(fetchCutLoomWidgetSummary(cfg), null, 2));
      } else if (startWidgetServer) {
        startWidgetServer(cfg);
        await new Promise(() => {});
      }
    } else {
      console.log('用法：hub doctor [--brand 品牌] [--target-brand 积微品牌] | login [--brand 品牌] [--target-brand 积微品牌] | run <dir> [--only a,b] [--force] | sync <epId> | collect [--brand 品牌] | comments [--brand 品牌] [--target-brand 积微品牌] [--work 平台:作品ID] | web | widget-preview | status [epId]');
    }
  } finally {
    db.close();
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error('Sidecar 出错：', e.message);
    process.exit(1);
  });
}
