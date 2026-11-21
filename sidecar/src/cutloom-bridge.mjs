import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { ALL_PLATFORMS, SLUG_TO_CN, isExecutableFile, resolveCutLoomBin } from './config.mjs';

export function resolveCutLoomRoot(config, rootOverride) {
  return rootOverride || config.cutloomRoot || path.join(os.homedir(), 'Library', 'Application Support', 'MediaWorkbench');
}

export function runCutLoomCLI(config, cliArgs, { rootOverride } = {}) {
  const bin = config.cutloomBin || resolveCutLoomBin();
  if (!isExecutableFile(bin)) {
    throw new Error(`找不到积微可执行文件：${bin}`);
  }
  const fullArgs = [...cliArgs];
  const effectiveRoot = rootOverride || config.cutloomRoot;
  if (effectiveRoot && !fullArgs.includes('--root')) {
    fullArgs.push('--root', effectiveRoot);
  }
  const stdout = execFileSync(bin, fullArgs, { encoding: 'utf8', maxBuffer: 10 * 1024 * 1024 });
  return stdout;
}

export function fetchCutLoomAccounts(config, opts = {}) {
  const raw = runCutLoomCLI(config, ['--export', 'accounts'], opts);
  const parsed = JSON.parse(raw);
  return parsed.accounts || [];
}

/// The sidecar's slug for a platform as 积微 spells it, with the same aliases the app accepts (PanelUI
/// displayPlatformName): 「B站」「bilibili」 → bilibili, 「twitter」 → x. null for one the sidecar has no pages for.
export function platformSlug(name) {
  const key = String(name || '').trim().toLowerCase();
  const aliases = {
    bilibili: ['bilibili', 'b站'],
    youtube: ['youtube', 'yt'],
    douyin: ['douyin', '抖音'],
    xhs: ['xiaohongshu', 'xhs', '小红书'],
    channels: ['shipinhao', 'channels', '视频号'],
    x: ['x', 'twitter'],
    instagram: ['instagram', 'ig'],
  };
  return Object.keys(aliases).find((slug) => aliases[slug].includes(key)) || null;
}

/// Each account's works as 复盘 lists them (`--export account-works`): ids, titles, links and the comment count the
/// platform last reported.
export function fetchCutLoomAccountWorks(config, opts = {}) {
  const raw = runCutLoomCLI(config, ['--export', 'account-works'], opts);
  return JSON.parse(raw).accounts || [];
}

export function matchingAccounts(accounts, brand, platformSlugOrName) {
  const slug = platformSlug(platformSlugOrName);
  return accounts.filter((a) => a.enabled && a.brand === brand && slug && platformSlug(a.platform) === slug);
}

/// The platforms this brand has enabled accounts for in 积微, in the sidecar's order: the only pages logging in,
/// the 登录体检 and collecting open. A platform the brand never added stays closed.
export function accountPlatforms(accounts, brand) {
  return ALL_PLATFORMS.filter((slug) => matchingAccounts(accounts, brand, slug).length > 0);
}

/// Which 积微 brand a browser profile's captures belong to: the one named exactly like it, else the single brand whose
/// name contains it or is contained in it (「莫扬」 ↔ 「莫扬Moyang」), as the 账号 page pairs them. Two such brands, or
/// none: null — better unrecorded than written to the wrong group of accounts.
export function resolveTargetBrand(accounts, profileBrand) {
  const brands = [...new Set(accounts.filter((a) => a.enabled).map((a) => a.brand))];
  if (brands.includes(profileBrand)) return profileBrand;
  const fold = (s) => String(s || '').toLowerCase().replace(/\s+/g, '');
  const target = fold(profileBrand);
  if (!target) return null;
  const near = brands.filter((b) => fold(b) && (fold(b).includes(target) || target.includes(fold(b))));
  return near.length === 1 ? near[0] : null;
}

/// The one enabled account of this brand on this platform. Two of them (积微 allows it) and nothing here says which
/// one the browser was signed in to, so null: better unrecorded than put on the wrong account.
export function matchAccountId(accounts, brand, platformSlugOrName) {
  const hits = matchingAccounts(accounts, brand, platformSlugOrName);
  return hits.length === 1 ? hits[0].id : null;
}

/// Strictly submits via `--source agent:maitian-chrome` so CutLoom holds the snapshot in `pending` review.
export function submitPendingFollowerSnapshot(config, {
  accountId,
  date,
  followers,
  source = 'agent:maitian-chrome',
  capturedAt = null,
  rootOverride,
} = {}) {
  if (!accountId) throw new Error('submitPendingFollowerSnapshot 缺少 accountId');
  const safeSource = String(source || '').startsWith('agent:') ? source : `agent:${source || 'maitian-chrome'}`;
  const stdout = runCutLoomCLI(
    config,
    [
      'account', 'snapshot', 'add',
      '--account', accountId,
      '--date', date,
      '--followers', String(Math.round(followers)),
      '--source', safeSource,
      ...(capturedAt ? ['--captured-at', capturedAt] : []),
    ],
    { rootOverride }
  );
  return JSON.parse(stdout);
}

/// A follower count read from the platform's own creator back-end in the brand's signed-in browser
/// (`--source browser:<profile>`): 积微 takes it at once — except over a day you typed in (that one waits in 待审), or
/// over a past day that already has a count. `unchanged` says the day was left as it was.
export function submitFollowerSnapshot(config, { accountId, date, followers, profileKey, capturedAt = null, rootOverride } = {}) {
  if (!accountId) throw new Error('submitFollowerSnapshot 缺少 accountId');
  const key = String(profileKey || 'chrome').toLowerCase().replace(/[^a-z0-9-]/g, '-').slice(0, 40) || 'chrome';
  const stdout = runCutLoomCLI(config, [
    'account', 'snapshot', 'add',
    '--account', accountId,
    '--date', date,
    '--followers', String(Math.round(followers)),
    '--source', `browser:${key}`,
    ...(capturedAt ? ['--captured-at', capturedAt] : []),
  ], { rootOverride });
  return JSON.parse(stdout);
}

export function fetchEpisodeAgentManifest(config, episodeId, opts = {}) {
  const stdout = runCutLoomCLI(config, ['--export', 'agent', '--id', episodeId], opts);
  return JSON.parse(stdout);
}

export function writeIngestVideoDataProposal(config, {
  episodeId,
  brand,
  records,
  sampleBucketISO = new Date().toISOString().slice(0, 13),
  rootOverride,
} = {}) {
  if (!episodeId || !Array.isArray(records) || !records.length) return null;
  const manifest = fetchEpisodeAgentManifest(config, episodeId, { rootOverride });
  const baseMeta = manifest.base || {};
  if (!baseMeta.stateId || !baseMeta.hash) {
    throw new Error(`Inchwise --export agent 缺少 base 元数据（episode=${episodeId}）`);
  }

  const nowISO = new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');
  const normalizedRecords = records.map((rec) => {
    const platName = SLUG_TO_CN[rec.platform] || rec.platform;
    return {
      match: {
        episodeId,
        platform: platName,
        ...(rec.platformPostId ? { platformPostId: rec.platformPostId } : {}),
        ...(rec.url ? { url: rec.url } : {}),
      },
      binding: {
        platform: platName,
        ...(rec.platformPostId ? { platformPostId: rec.platformPostId } : {}),
        ...(rec.url ? { url: rec.url } : {}),
        ...(rec.publishedAt ? { publishedAt: rec.publishedAt } : {}),
        ...(rec.accountId ? { accountId: rec.accountId } : {}),
      },
      metrics: [
        {
          observedAt: String(rec.observedAt || nowISO).replace(/\.\d{3}Z$/, 'Z'),
          metricKind: rec.metricKind || 'cumulative',
          sourceRef: `maitian:sample:${episodeId}:${rec.platform}:${sampleBucketISO}`,
          values: {
            ...(rec.metrics?.views != null ? { views: Math.round(rec.metrics.views) } : {}),
            ...(rec.metrics?.likes != null ? { likes: Math.round(rec.metrics.likes) } : {}),
            ...(rec.metrics?.comments != null ? { comments: Math.round(rec.metrics.comments) } : {}),
            ...(rec.metrics?.shares != null ? { shares: Math.round(rec.metrics.shares) } : {}),
            ...(rec.metrics?.favorites != null ? { saves: Math.round(rec.metrics.favorites) } : {}),
          },
        },
      ],
    };
  });

  const digest = crypto
    .createHash('sha256')
    .update(JSON.stringify({ episodeId, brand, sampleBucketISO, normalizedRecords }))
    .digest('hex')
    .slice(0, 12);

  const proposal = {
    schemaVersion: 'handoff.v2',
    kind: 'proposal',
    action: 'ingest_video_data',
    id: `prop_maitian_${episodeId.replace(/[^A-Za-z0-9_-]/g, '_')}_${digest}`,
    createdAt: nowISO,
    correlationId: `maitian-collect-${episodeId}-${sampleBucketISO}`,
    idempotencyKey: `maitian:sweep:${episodeId}:${sampleBucketISO}:${digest}`,
    actor: { id: 'maitian-chrome', kind: 'agent' },
    base: {
      stateId: baseMeta.stateId,
      objectId: episodeId,
      revision: baseMeta.revision,
      hash: baseMeta.hash,
      objectRevision: baseMeta.objectRevision ?? 0,
      touchedFields: ['metrics', 'releases'],
    },
    ops: [
      {
        op: 'ingest_video_data',
        records: normalizedRecords,
      },
    ],
  };

  const root = resolveCutLoomRoot(config, rootOverride);
  const inboxDir = path.join(root, 'handoff', 'inbox');
  fs.mkdirSync(inboxDir, { recursive: true });
  const safeEp = episodeId.replace(/[^A-Za-z0-9._-]/g, '_');
  const filePath = path.join(inboxDir, `maitian-telemetry-${safeEp}-${sampleBucketISO.replace(/[^A-Za-z0-9]/g, '')}-${digest.slice(0, 6)}.json`);
  fs.writeFileSync(filePath, JSON.stringify(proposal, null, 2));

  const validateMsg = runCutLoomCLI(config, ['--validate', filePath], { rootOverride });
  if (!validateMsg.includes('proposal 可预演')) {
    throw new Error(`Inchwise --validate 未通过：${validateMsg}`);
  }
  return { filePath, proposal, validateMessage: validateMsg.trim() };
}

export function fetchWidgetSummary(config, opts = {}) {
  const stdout = runCutLoomCLI(config, ['--export', 'widget-summary'], opts);
  return JSON.parse(stdout);
}

export function fetchCohortReview(config, itemId = null, opts = {}) {
  const args = ['--export', 'cohort-review', ...(itemId ? ['--id', itemId] : [])];
  const stdout = runCutLoomCLI(config, args, opts);
  return JSON.parse(stdout);
}
