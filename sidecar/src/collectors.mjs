import fs from 'node:fs';
import path from 'node:path';
import { onAbort } from './abort.mjs';
import { SLUG_TO_CN, loadConfig, resolveBrandProfile, sameBrowser } from './config.mjs';
import { openSidecarDB } from './db.mjs';
import { ChromeDriver } from './driver.mjs';
import { createNotifier } from './feishu.mjs';
import { scrapeFollowersForProfile } from './followers.mjs';
import { platformMetricCollectors } from './metrics.mjs';
import {
  accountPlatforms,
  fetchCutLoomAccounts,
  matchAccountId,
  matchingAccounts,
  resolveTargetBrand,
  submitFollowerSnapshot,
  writeIngestVideoDataProposal,
} from './cutloom-bridge.mjs';

export async function collectBrandTelemetry({
  config = loadConfig(),
  db = openSidecarDB(),
  brand,
  targetBrand = null,
  rootOverride,
  drvFactory,
  notify,
  only = null,
  skip = [],
  now = new Date(),
  accounts: givenAccounts = null,
} = {}) {
  const profile = resolveBrandProfile(brand, config);
  const sendNote = notify || createNotifier(config);
  const accounts = givenAccounts || fetchCutLoomAccounts(config, { rootOverride });
  // The 积微 brand these pages belong to (the 账号 page names it; else it's worked out from the profile's name).
  const accountBrand = targetBrand || resolveTargetBrand(accounts, profile.brand) || profile.brand;
  // Only the platforms this brand has accounts on: the others have nowhere to go, so their pages aren't opened.
  const platforms = accountPlatforms(accounts, accountBrand).filter((id) => (!only || only.includes(id)) && !skip.includes(id));
  if (!platforms.length) {
    return { brand: profile.brand, accountBrand, platforms, noAccounts: true, followers: {}, metricProposals: [] };
  }
  // The same Chrome a 填表 run may be using: take it in turn, so collecting never closes it under that run.
  const leaseOwner = `collect:${process.pid}:${Date.now()}`;
  if (db.acquireLease && !db.acquireLease(profile.key, leaseOwner)) {
    throw new Error(`品牌「${profile.brand}」的专用 Chrome 正被另一个任务使用，这次没有采集`);
  }
  const forget = onAbort(() => db.releaseLease?.(profile.key, leaseOwner));
  const drv = (drvFactory || ((p) => new ChromeDriver(config, p)))({ ...profile, chromeBin: config.chromeBin });
  const bucketISO = now.toISOString().slice(0, 13);

  try {
    await drv.ensure();

    // 1. Scrape brand followers & queue strictly as pending agent snapshots in CutLoom
    const scrapedFollowers = await scrapeFollowersForProfile(drv, profile, { only: platforms });
    const followerResults = {};
    for (const [slug, res] of Object.entries(scrapedFollowers)) {
      if (!res || res.error) {
        followerResults[slug] = res || { status: 'missing' };
        continue;
      }
      const accountId = matchAccountId(accounts, accountBrand, slug);
      if (!accountId) {
        const ambiguous = matchingAccounts(accounts, accountBrand, slug).length > 1;
        followerResults[slug] = { total: res.total, skippedReason: ambiguous ? 'ambiguous_cutloom_account' : 'no_matching_cutloom_account' };
        continue;
      }
      // Each day read goes into 积微 at once (see submitFollowerSnapshot): 「今天」 and its curve follow.
      const queuedDays = [];
      // Oldest first, so a day is judged against the days before it (the zero guard looks back, not forward).
      for (const point of [...(res.series || [])].sort((a, b) => (a.day < b.day ? -1 : 1))) {
        const out = submitFollowerSnapshot(config, {
          accountId,
          date: point.day,
          followers: point.total,
          profileKey: profile.key,
          capturedAt: res.observedAt,
          rootOverride,
        });
        queuedDays.push({ date: point.day, followers: point.total, status: out.unchanged ? 'kept' : (out.status || 'pending') });
      }
      followerResults[slug] = { accountId, total: res.total, queued: queuedDays, ...(res.historyError ? { historyError: res.historyError } : {}) };
    }

    // 2. Scrape metrics for this brand's published/recent episodes & batch into handoff/inbox/
    const brandEpisodes = db.episodes().filter((e) => sameBrowser(e.brand || config.defaultBrand, profile, config));
    const metricProposals = [];
    for (const ep of brandEpisodes) {
      let pj = null;
      try {
        pj = JSON.parse(fs.readFileSync(path.join(ep.dir, 'publish.json'), 'utf8'));
      } catch {
        continue;
      }
      const epID = pj.x_cutloom?.episodeId || ep.id;
      const tasks = db.getTasks(ep.id);
      const records = [];

      for (const t of tasks) {
        if (!platforms.includes(t.platform)) continue;
        if (t.state !== 'published') continue;
        const fn = platformMetricCollectors[t.platform];
        if (!fn) continue;
        const p = pj.platforms?.[t.platform] || {};
        let collected = null;
        try {
          collected = await fn(drv, { url: t.url || '', p, detail: t.detail || '' });
        } catch (e) {
          db.log(ep.id, t.platform, 'collect-error', e.message);
        }
        if (!collected) continue;

        records.push({
          platform: t.platform,
          url: t.url || undefined,
          accountId: p.accountId || matchAccountId(accounts, accountBrand, t.platform),
          observedAt: now.toISOString(),
          metricKind: 'cumulative',
          metrics: collected,
        });
      }

      if (records.length) {
        const queued = writeIngestVideoDataProposal(config, {
          episodeId: epID,
          brand: profile.brand,
          records,
          sampleBucketISO: bucketISO,
          rootOverride,
        });
        if (queued) {
          metricProposals.push({ episodeId: epID, count: records.length, filePath: queued.filePath });
        }
      }
    }

    const days = Object.values(followerResults).flatMap((x) => x.queued || []);
    const updated = days.filter((d) => d.status === 'active').length;
    const waiting = days.filter((d) => d.status === 'pending').length;
    const totalMetricRecords = metricProposals.reduce((n, x) => n + x.count, 0);
    if (updated > 0 || waiting > 0 || totalMetricRecords > 0) {
      const lines = ['📥 浏览器助手采集完成'];
      if (updated) lines.push(`粉丝数：更新了 ${updated} 天，积微「今天」已同步`);
      if (waiting) lines.push(`粉丝数：${waiting} 天和手填的数不同，在「账号」页待审`);
      if (totalMetricRecords) lines.push(`作品数据提案：${metricProposals.length} 份（${totalMetricRecords} 条平台记录），在「今天」与「账号」页确认采纳`);
      await sendNote(lines.join('\n'), { brand: profile.brand });
    }

    return { brand: profile.brand, accountBrand, platforms, followers: followerResults, metricProposals };
  } finally {
    // Collecting runs unattended: don't leave a debugging port on the signed-in Chrome it opened.
    await (drv.shutdownIfStarted ? drv.shutdownIfStarted() : drv.close()).catch(() => {});
    db.releaseLease?.(profile.key, leaseOwner);
    forget();
  }
}

export async function collectAll({ config = loadConfig(), db = openSidecarDB(), brand = null, ...rest } = {}) {
  const brands = brand ? [brand] : Object.keys(config.profiles);
  const results = {};
  // Every browser at once: two of them pairing with the same 积微 brand would write two counts to one account.
  // The one named exactly like the brand keeps it; otherwise none does (better unrecorded than mixed up).
  let claimed = null;
  if (!brand && !rest.targetBrand) {
    try {
      const accounts = rest.accounts || fetchCutLoomAccounts(config, { rootOverride: rest.rootOverride });
      const target = Object.fromEntries(brands.map((b) => [b, resolveTargetBrand(accounts, resolveBrandProfile(b, config).brand)]));
      claimed = Object.fromEntries(brands.map((b) => {
        const rivals = brands.filter((o) => target[o] && target[o] === target[b]);
        return [b, rivals.length <= 1 || resolveBrandProfile(b, config).brand === target[b]];
      }));
    } catch {}
  }
  for (const b of brands) {
    if (claimed && !claimed[b]) {
      results[b] = { brand: b, skipped: '和另一个浏览器对上了积微里同一个账号分组，这次没有采集，免得写错账号', followers: {}, metricProposals: [] };
      continue;
    }
    results[b] = await collectBrandTelemetry({ config, db, brand: b, ...rest });
  }
  return results;
}
