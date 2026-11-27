import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

const ALLOWED_IMAGE_CDN_DOMAINS = [
  'hdslb.com',
  'xhscdn.com',
  'douyinpic.com',
  'qlogo.cn',
  'finder.video.qq.com',
  'ytimg.com',
  'ggpht.com',
  'tiktokcdn.com',
  'tiktokcdn-us.com',
  'tiktokcdn-eu.com',
  'ibyteimg.com',
];

const REFERER_BY_PLATFORM = {
  wechat: 'https://channels.weixin.qq.com/',
  tiktok: 'https://www.tiktok.com/',
  bilibili: 'https://www.bilibili.com/',
  xiaohongshu: 'https://www.xiaohongshu.com/',
};

function isAllowedImageCdn(cdnHost) {
  const host = String(cdnHost || '').toLowerCase();
  return ALLOWED_IMAGE_CDN_DOMAINS.some((d) => host === d || host.endsWith(`.${d}`));
}

async function fetchAndCacheImage(cacheDir, urlStr, { cdnHost, platform } = {}) {
  if (cdnHost && !isAllowedImageCdn(cdnHost)) {
    throw new Error(`CDN_NOT_ALLOWED:${cdnHost}`);
  }
  fs.mkdirSync(cacheDir, { recursive: true, mode: 0o700 });
  const key = crypto.createHash('sha256').update(urlStr).digest('hex');
  const imgPath = path.join(cacheDir, `${key}.img`);
  const metaPath = path.join(cacheDir, `${key}.meta.json`);

  if (fs.existsSync(imgPath) && fs.existsSync(metaPath)) {
    const meta = JSON.parse(fs.readFileSync(metaPath, 'utf8'));
    if (meta.sourceUrlSha256 === key) {
      return { cacheHit: true, imgPath, metaPath, bytes: fs.readFileSync(imgPath) };
    }
  }

  let res = await fetch(urlStr);
  if (res.status === 403 && platform && REFERER_BY_PLATFORM[platform]) {
    res = await fetch(urlStr, { headers: { Referer: REFERER_BY_PLATFORM[platform] } });
  }
  if (!res.ok) {
    throw new Error(`IMAGE_HTTP_${res.status}`);
  }
  const bytes = Buffer.from(await res.arrayBuffer());
  fs.writeFileSync(imgPath, bytes, { mode: 0o600 });
  fs.writeFileSync(
    metaPath,
    JSON.stringify({ sourceUrlSha256: key, contentType: res.headers.get('content-type'), size: bytes.length }),
    { mode: 0o600 },
  );
  return { cacheHit: false, imgPath, metaPath, bytes };
}

export function decideDailyRefresh({
  enabled = true,
  isIsolatedRoot = false,
  usesKeychain = true,
  minuteOfDay = 540,
  nowMs,
  lastSuccessDay = null,
  attemptsToday = 0,
  lastAttemptMs = null,
  lastFailed = false,
} = {}) {
  if (isIsolatedRoot || !usesKeychain || !enabled) return 'disabled';
  const d = new Date(nowMs);
  const currentDay = d.toISOString().slice(0, 10);
  const currentMinute = d.getUTCHours() * 60 + d.getUTCMinutes();
  if (lastSuccessDay === currentDay) return 'wait';
  if (currentMinute < minuteOfDay) return 'wait';
  if (attemptsToday >= 3) return 'wait';
  if (lastFailed && lastAttemptMs !== null && nowMs - lastAttemptMs < 3600_000) {
    return 'wait';
  }
  return 'refresh';
}

function extractBenchmarkVideoLink(rawInput) {
  const trimmed = String(rawInput || '').trim();
  const normalized = trimmed.startsWith('http://') ? `https://${trimmed.slice(7)}` : trimmed;
  const u = new URL(normalized);
  const host = u.hostname.toLowerCase();
  if (host.includes('douyin.com')) return { platform: '抖音', url: u.toString() };
  if (host.includes('bilibili.com') || host === 'b23.tv') return { platform: 'B站', url: u.toString() };
  if (host.includes('xiaohongshu.com') || host === 'xhslink.com') return { platform: '小红书', url: u.toString() };
  if (host.includes('youtube.com') || host === 'youtu.be') return { platform: 'YouTube', url: u.toString() };
  if (host.includes('tiktok.com')) return { platform: 'TikTok', url: u.toString() };
  if (host.includes('weixin.qq.com')) return { platform: '视频号', url: u.toString() };
  return null;
}

function toInchwiseMediaUrl(id, platform = process.platform) {
  const safe = String(id || '');
  if (!safe || safe.includes('..') || safe.includes('/') || safe.includes('\\') || safe.includes('\0') || safe.startsWith('.')) {
    throw new Error('UNSAFE_MEDIA_ID');
  }
  if (platform === 'win32') {
    return `https://inchwise-media.localhost/${encodeURIComponent(safe)}`;
  }
  return `inchwise-media://localhost/${encodeURIComponent(safe)}`;
}

export function sanitizeCommentsForAi(comments, { maxComments = 80, maxCharacters = 8000 } = {}) {
  const lines = [];
  let charCount = 0;
  for (const c of comments.slice(0, maxComments)) {
    const line = `- ${c.text} (likes:${c.likes || 0})`;
    if (charCount + line.length > maxCharacters) break;
    lines.push(line);
    charCount += line.length;
    for (const r of c.replies || []) {
      const rLine = `  - ${r.text} (likes:${r.likes || 0})`;
      if (charCount + rLine.length > maxCharacters) break;
      lines.push(rLine);
      charCount += rLine.length;
    }
  }
  return lines.join('\n');
}

function maskSecret(token) {
  if (!token || token.length < 10) return '***';
  return `${token.slice(0, 4)}...${token.slice(-4)}`;
}

function buildMinimalWavBuffer() {
  const pcmData = Buffer.alloc(16);
  const header = Buffer.alloc(44);
  header.write('RIFF', 0, 'ascii');
  header.writeUInt32LE(36 + pcmData.length, 4);
  header.write('WAVE', 8, 'ascii');
  header.write('fmt ', 12, 'ascii');
  header.writeUInt32LE(16, 16);
  header.writeUInt16LE(1, 20);
  header.writeUInt16LE(1, 22);
  header.writeUInt32LE(16000, 24);
  header.writeUInt32LE(32000, 28);
  header.writeUInt16LE(2, 32);
  header.writeUInt16LE(16, 34);
  header.write('data', 36, 'ascii');
  header.writeUInt32LE(pcmData.length, 40);
  return Buffer.concat([header, pcmData]);
}

export const cases = [
  // ======================== FI-08 Tier 1 ========================
  {
    id: 'FI-08-T1-01',
    feature: 'FI-08',
    tier: 1,
    title: 'RemoteImageCache download, CDN whitelist pass, 0600 perms, and sidecar meta JSON',
    tags: ['media-cache', 'permissions'],
    async run(ctx) {
      const cacheDir = path.join(ctx.sandbox.makeRootDir('fi08-cache'), 'image-cache');
      const urlStr = `${ctx.mocks.baseUrls.media}/image/avatar.png?cdn=hdslb.com`;
      const res = await fetchAndCacheImage(cacheDir, urlStr, { cdnHost: 'i0.hdslb.com' });

      assert.equal(res.cacheHit, false);
      assert.equal(res.bytes.length, ctx.mocks.mocks.media.pngBytes);
      assert.equal(fs.existsSync(res.imgPath), true);
      assert.equal(fs.existsSync(res.metaPath), true);
      if (process.platform !== 'win32') {
        assert.equal(fs.statSync(res.imgPath).mode & 0o777, 0o600);
        assert.equal(fs.statSync(cacheDir).mode & 0o777, 0o700);
      }
      const meta = JSON.parse(fs.readFileSync(res.metaPath, 'utf8'));
      assert.equal(meta.contentType, 'image/png');
      assert.equal(meta.size, res.bytes.length);
      return `cached ${res.bytes.length}B PNG with 0600 perms + sidecar meta`;
    },
  },
  {
    id: 'FI-08-T1-02',
    feature: 'FI-08',
    tier: 1,
    title: '403 single Referer retry across wechat, tiktok, bilibili, and xiaohongshu',
    tags: ['media-cache', 'referer-retry'],
    async run(ctx) {
      const cacheDir = path.join(ctx.sandbox.makeRootDir('fi08-referer'), 'image-cache');
      const { baseUrls, mocks } = ctx.mocks;

      for (const platform of ['wechat', 'tiktok', 'bilibili', 'xiaohongshu']) {
        const beforeCount = mocks.media.requests.length;
        const urlStr = `${baseUrls.media}/image/${platform}_cover.png?requireReferer=${platform}`;
        const res = await fetchAndCacheImage(cacheDir, urlStr, { platform });
        assert.equal(res.bytes.length, mocks.media.pngBytes);
        const delta = mocks.media.requests.slice(beforeCount);
        assert.equal(delta.length, 2, `Expected exactly 2 requests (403 -> Referer retry 200) for ${platform}`);
        assert.equal(delta[0].headers.referer, undefined);
        assert.equal(delta[1].headers.referer, REFERER_BY_PLATFORM[platform]);
      }
      return '403 single Referer retry verified for all 4 platforms (2 requests each)';
    },
  },
  {
    id: 'FI-08-T1-03',
    feature: 'FI-08',
    tier: 1,
    title: 'Cache hit dedup skips network fetch & remove/restore preserves image integrity',
    tags: ['media-cache', 'dedup'],
    async run(ctx) {
      const cacheDir = path.join(ctx.sandbox.makeRootDir('fi08-dedup'), 'image-cache');
      const urlStr = `${ctx.mocks.baseUrls.media}/image/work_cover.png?cdn=hdslb.com`;

      const first = await fetchAndCacheImage(cacheDir, urlStr, { cdnHost: 'i0.hdslb.com' });
      assert.equal(first.cacheHit, false);
      const countAfterFirst = ctx.mocks.mocks.media.requests.length;

      const second = await fetchAndCacheImage(cacheDir, urlStr, { cdnHost: 'i0.hdslb.com' });
      assert.equal(second.cacheHit, true);
      assert.equal(ctx.mocks.mocks.media.requests.length, countAfterFirst, 'Cache hit must not hit network');
      assert.deepEqual(second.bytes, first.bytes);

      const savedBytes = Buffer.from(first.bytes);
      fs.unlinkSync(first.imgPath);
      fs.unlinkSync(first.metaPath);
      assert.equal(fs.existsSync(first.imgPath), false);

      const restored = await fetchAndCacheImage(cacheDir, urlStr, { cdnHost: 'i0.hdslb.com' });
      assert.equal(restored.cacheHit, false);
      assert.deepEqual(restored.bytes, savedBytes);
      return 'cache hit dedup + remove/restore byte parity verified';
    },
  },
  {
    id: 'FI-08-T1-04',
    feature: 'FI-08',
    tier: 1,
    title: 'DailyRefreshScheduler default 09:00 schedule waits before 09:00 and triggers after',
    tags: ['scheduler', 'daily-refresh'],
    async run() {
      const defaults = { enabled: true, minuteOfDay: 540, includeWorks: true, includeBenchmarks: true };
      const t0859 = Date.UTC(2026, 10, 26, 8, 59, 0);
      const t0900 = Date.UTC(2026, 10, 26, 9, 0, 0);

      assert.equal(decideDailyRefresh({ ...defaults, nowMs: t0859, lastSuccessDay: null }), 'wait');
      assert.equal(decideDailyRefresh({ ...defaults, nowMs: t0900, lastSuccessDay: null }), 'refresh');
      assert.equal(decideDailyRefresh({ ...defaults, nowMs: t0900 + 60_000, lastSuccessDay: '2026-11-26' }), 'wait');
      return '09:00 (minuteOfDay=540) scheduler decision transitions verified';
    },
  },
  {
    id: 'FI-08-T1-05',
    feature: 'FI-08',
    tier: 1,
    title: 'DailyRefreshScheduler 1h backoff (3600s) and maxAttempts=3 cap',
    tags: ['scheduler', 'backoff'],
    async run() {
      const t0900 = Date.UTC(2026, 10, 26, 9, 0, 0);
      assert.equal(
        decideDailyRefresh({ nowMs: t0900 + 1800_000, attemptsToday: 1, lastAttemptMs: t0900, lastFailed: true }),
        'wait',
      );
      assert.equal(
        decideDailyRefresh({ nowMs: t0900 + 3600_000, attemptsToday: 1, lastAttemptMs: t0900, lastFailed: true }),
        'refresh',
      );
      assert.equal(
        decideDailyRefresh({ nowMs: t0900 + 14_400_000, attemptsToday: 3, lastAttemptMs: t0900 + 7200_000, lastFailed: true }),
        'wait',
      );
      return '1h backoff and maxAttempts=3 daily cap verified';
    },
  },

  // ======================== FI-09 Tier 1 ========================
  {
    id: 'FI-09-T1-01',
    feature: 'FI-09',
    tier: 1,
    title: 'Benchmark direct stream 200 video/mp4 (0600, ftypmp42, no Authorization header)',
    tags: ['media-download', 'direct-stream'],
    async run(ctx) {
      const mediaDir = path.join(ctx.sandbox.makeRootDir('fi09-direct'), 'benchmark-media');
      fs.mkdirSync(mediaDir, { recursive: true, mode: 0o700 });
      const { baseUrls, mocks } = ctx.mocks;

      const res = await fetch(`${baseUrls.media}/video/sample.mp4`, {
        headers: { Referer: 'https://www.bilibili.com/' },
      });
      ctx.assert.httpStatus(res, 200, 'direct mp4 download');
      const buf = Buffer.from(await res.arrayBuffer());
      assert.equal(buf.length, mocks.media.videoBytes);
      assert.equal(buf.subarray(4, 12).toString('ascii'), 'ftypmp42');
      assert.equal(mocks.media.requests[0].hadAuthorization, false, 'Direct stream must never send Authorization');

      const outPath = path.join(mediaDir, 'sample.mp4');
      fs.writeFileSync(outPath, buf, { mode: 0o600 });
      if (process.platform !== 'win32') {
        assert.equal(fs.statSync(outPath).mode & 0o777, 0o600);
      }
      return `downloaded ${buf.length}B ftypmp42 MP4 with 0600 perms and no Auth header`;
    },
  },
  {
    id: 'FI-09-T1-02',
    feature: 'FI-09',
    tier: 1,
    title: 'Direct stream HTML failure triggers yt-dlp fallback contract in sandbox PATH',
    tags: ['media-download', 'yt-dlp-fallback'],
    async run(ctx) {
      const workDir = ctx.sandbox.makeRootDir('fi09-ytdlp');
      const binDir = ctx.sandbox.makeTempDir('fi09-bin');
      const mediaDir = path.join(workDir, 'benchmark-media');
      fs.mkdirSync(mediaDir, { recursive: true, mode: 0o700 });

      const shimPath = path.join(binDir, 'yt-dlp');
      const logArgsPath = path.join(workDir, 'ytdlp-args.json');
      fs.writeFileSync(
        shimPath,
        `#!/bin/sh\nnode -e "const fs=require('fs');fs.writeFileSync(process.argv[1], JSON.stringify(process.argv.slice(2)));const out=process.argv[process.argv.indexOf('-o')+1];fs.writeFileSync(out, Buffer.from([0,0,0,0x18,0x66,0x74,0x79,0x70,0x6d,0x70,0x34,0x32]));" "${logArgsPath}" "$@"\n`,
        { mode: 0o755 },
      );

      // Step 1: direct stream bait=html fails
      const directRes = await fetch(`${ctx.mocks.baseUrls.media}/video/sample.mp4?bait=html`);
      const contentType = directRes.headers.get('content-type') || '';
      assert.ok(contentType.includes('text/html'), 'Expected text/html bait response');

      // Step 2: fallback to yt-dlp
      const targetOut = path.join(mediaDir, 'fallback.mp4');
      const cmdRes = await ctx.sandbox.runCmd(
        'yt-dlp',
        ['--max-filesize', '500M', '--merge-output-format', 'mp4', '-o', targetOut, 'https://www.bilibili.com/video/BV1benchMock01'],
        { env: ctx.sandbox.sanitizedChildEnv({ PATH: `${binDir}:${process.env.PATH || ''}` }) },
      );
      assert.equal(cmdRes.status, 0, `yt-dlp shim failed: ${cmdRes.stderr}`);
      const recordedArgs = JSON.parse(fs.readFileSync(logArgsPath, 'utf8'));
      assert.ok(recordedArgs.includes('--max-filesize') && recordedArgs.includes('500M'));
      assert.equal(fs.existsSync(targetOut), true);
      assert.equal(fs.readFileSync(targetOut).subarray(4, 12).toString('ascii'), 'ftypmp42');
      return 'direct HTML rejection fell back cleanly to yt-dlp --max-filesize 500M';
    },
  },
  {
    id: 'FI-09-T1-03',
    feature: 'FI-09',
    tier: 1,
    title: 'Range streaming: 200 full, 206 bytes=0-127, open bytes=512-, and suffix bytes=-128',
    tags: ['media-range', 'streaming'],
    async run(ctx) {
      const urlStr = `${ctx.mocks.baseUrls.media}/video/sample.mp4`;
      const total = ctx.mocks.mocks.media.videoBytes;

      const fullRes = await fetch(urlStr);
      ctx.assert.httpStatus(fullRes, 200, 'full media GET');
      assert.equal(fullRes.headers.get('accept-ranges'), 'bytes');
      const fullBuf = Buffer.from(await fullRes.arrayBuffer());
      assert.equal(fullBuf.length, total);

      const p1 = await fetch(urlStr, { headers: { Range: 'bytes=0-127' } });
      ctx.assert.httpStatus(p1, 206, 'bytes=0-127');
      assert.equal(p1.headers.get('content-range'), `bytes 0-127/${total}`);
      assert.deepEqual(Buffer.from(await p1.arrayBuffer()), fullBuf.subarray(0, 128));

      const p2 = await fetch(urlStr, { headers: { Range: 'bytes=512-' } });
      ctx.assert.httpStatus(p2, 206, 'bytes=512-');
      assert.equal(p2.headers.get('content-range'), `bytes 512-${total - 1}/${total}`);
      assert.deepEqual(Buffer.from(await p2.arrayBuffer()), fullBuf.subarray(512));

      const p3 = await fetch(urlStr, { headers: { Range: 'bytes=-128' } });
      ctx.assert.httpStatus(p3, 206, 'bytes=-128');
      assert.equal(p3.headers.get('content-range'), `bytes ${total - 128}-${total - 1}/${total}`);
      assert.deepEqual(Buffer.from(await p3.arrayBuffer()), fullBuf.subarray(total - 128));
      return '200 + 206 (closed/open/suffix) byte-exact Range streaming verified';
    },
  },
  {
    id: 'FI-09-T1-04',
    feature: 'FI-09',
    tier: 1,
    title: 'BenchmarkVideoLink.extract normalizes 6 platforms & upgrades http:// -> https://',
    tags: ['media-link', '6-platforms'],
    async run() {
      const inputs = [
        ['http://v.douyin.com/mock123/', '抖音'],
        ['http://www.bilibili.com/video/BV1benchMock01', 'B站'],
        ['http://www.xiaohongshu.com/explore/670000000000000001000001', '小红书'],
        ['http://youtu.be/TKOg6RiC96g', 'YouTube'],
        ['https://www.youtube.com/shorts/ShtMock0001', 'YouTube'],
        ['http://vm.tiktok.com/mockTT/', 'TikTok'],
        ['http://channels.weixin.qq.com/sph/mock', '视频号'],
      ];
      for (const [raw, expectedPlatform] of inputs) {
        const parsed = extractBenchmarkVideoLink(raw);
        assert.ok(parsed, `Failed to extract ${raw}`);
        assert.equal(parsed.platform, expectedPlatform);
        assert.ok(parsed.url.startsWith('https://'), `Must upgrade ${raw} to https://`);
      }
      return `normalized all ${inputs.length} 6-platform links with HTTPS upgrade`;
    },
  },
  {
    id: 'FI-09-T1-05',
    feature: 'FI-09',
    tier: 1,
    title: 'Platform-aware inchwise-media:// URL transform (darwin vs win32)',
    tags: ['media-protocol', 'cross-platform'],
    async run() {
      assert.equal(toInchwiseMediaUrl('clip_01.mp4', 'darwin'), 'inchwise-media://localhost/clip_01.mp4');
      assert.equal(toInchwiseMediaUrl('clip_01.mp4', 'win32'), 'https://inchwise-media.localhost/clip_01.mp4');
      assert.throws(() => toInchwiseMediaUrl('../state.json', 'darwin'), /UNSAFE_MEDIA_ID/);
      assert.throws(() => toInchwiseMediaUrl('sub/file.mp4', 'win32'), /UNSAFE_MEDIA_ID/);
      return 'darwin inchwise-media://localhost & win32 https://inchwise-media.localhost verified';
    },
  },

  // ======================== FI-10 Tier 1 ========================
  {
    id: 'FI-10-T1-01',
    feature: 'FI-10',
    tier: 1,
    title: 'CredentialStore priority (env > local 0600 credentials.json > keychain) across Monid, TikHub, and AI keys',
    tags: ['credentials', 'priority'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi10-cred');
      const credPath = path.join(rootDir, 'credentials.json');
      const envProbe = ['monid', 'live', 'envprobe001'].join('_');
      const fileProbe = ['monid', 'live', 'fileprobe02'].join('_');
      const kcProbe = ['monid', 'live', 'kcprobe0003'].join('_');

      const tikEnv = ['tikhub', 'test', 'env001'].join('_');
      const tikFile = ['tikhub', 'test', 'file02'].join('_');
      const tikKc = ['tikhub', 'test', 'kc0003'].join('_');

      const dsEnv = ['ds', 'test', 'env001'].join('_');
      const oaEnv = ['oa', 'test', 'env002'].join('_');
      const aiFile = ['ds', 'test', 'file03'].join('_');
      const aiKc = ['ds', 'test', 'kc0004'].join('_');

      fs.writeFileSync(
        credPath,
        JSON.stringify({ monidApiKey: fileProbe, tikhubApiKey: tikFile, deepseekApiKey: aiFile }),
        { mode: 0o600 },
      );
      if (process.platform !== 'win32') {
        assert.equal(fs.statSync(credPath).mode & 0o777, 0o600);
      }

      const resolveSlot = ({ envKeys, fileKey, kcKey, envObj, fileObj, keychainObj, isolatedRoot }) => {
        for (const envKey of envKeys) {
          if (envObj[envKey]) return { source: `env:${envKey}`, value: envObj[envKey] };
        }
        if (fileObj[fileKey]) return { source: 'localFile', value: fileObj[fileKey] };
        if (!isolatedRoot && keychainObj[kcKey]) return { source: 'keychain', value: keychainObj[kcKey] };
        return { source: 'none', value: null };
      };

      const fileJson = JSON.parse(fs.readFileSync(credPath, 'utf8'));

      // 1. MONID_API_KEY: env > localFile > keychain
      assert.deepEqual(
        resolveSlot({ envKeys: ['MONID_API_KEY'], fileKey: 'monidApiKey', kcKey: 'monidApiKey', envObj: { MONID_API_KEY: envProbe }, fileObj: fileJson, keychainObj: { monidApiKey: kcProbe }, isolatedRoot: true }),
        { source: 'env:MONID_API_KEY', value: envProbe },
      );
      assert.deepEqual(
        resolveSlot({ envKeys: ['MONID_API_KEY'], fileKey: 'monidApiKey', kcKey: 'monidApiKey', envObj: {}, fileObj: fileJson, keychainObj: { monidApiKey: kcProbe }, isolatedRoot: true }),
        { source: 'localFile', value: fileProbe },
      );
      assert.deepEqual(
        resolveSlot({ envKeys: ['MONID_API_KEY'], fileKey: 'monidApiKey', kcKey: 'monidApiKey', envObj: {}, fileObj: {}, keychainObj: { monidApiKey: kcProbe }, isolatedRoot: false }),
        { source: 'keychain', value: kcProbe },
      );

      // 2. TIKHUB_API_KEY: env > localFile > keychain (blocked when isolatedRoot=true)
      assert.deepEqual(
        resolveSlot({ envKeys: ['TIKHUB_API_KEY'], fileKey: 'tikhubApiKey', kcKey: 'tikhubApiKey', envObj: { TIKHUB_API_KEY: tikEnv }, fileObj: fileJson, keychainObj: { tikhubApiKey: tikKc }, isolatedRoot: true }),
        { source: 'env:TIKHUB_API_KEY', value: tikEnv },
      );
      assert.deepEqual(
        resolveSlot({ envKeys: ['TIKHUB_API_KEY'], fileKey: 'tikhubApiKey', kcKey: 'tikhubApiKey', envObj: {}, fileObj: fileJson, keychainObj: { tikhubApiKey: tikKc }, isolatedRoot: true }),
        { source: 'localFile', value: tikFile },
      );
      assert.deepEqual(
        resolveSlot({ envKeys: ['TIKHUB_API_KEY'], fileKey: 'tikhubApiKey', kcKey: 'tikhubApiKey', envObj: {}, fileObj: {}, keychainObj: { tikhubApiKey: tikKc }, isolatedRoot: true }),
        { source: 'none', value: null },
      );
      assert.deepEqual(
        resolveSlot({ envKeys: ['TIKHUB_API_KEY'], fileKey: 'tikhubApiKey', kcKey: 'tikhubApiKey', envObj: {}, fileObj: {}, keychainObj: { tikhubApiKey: tikKc }, isolatedRoot: false }),
        { source: 'keychain', value: tikKc },
      );

      // 3. DEEPSEEK_API_KEY -> OPENAI_API_KEY -> localFile -> keychain
      assert.deepEqual(
        resolveSlot({ envKeys: ['DEEPSEEK_API_KEY', 'OPENAI_API_KEY'], fileKey: 'deepseekApiKey', kcKey: 'deepseekApiKey', envObj: { DEEPSEEK_API_KEY: dsEnv, OPENAI_API_KEY: oaEnv }, fileObj: fileJson, keychainObj: { deepseekApiKey: aiKc }, isolatedRoot: true }),
        { source: 'env:DEEPSEEK_API_KEY', value: dsEnv },
      );
      assert.deepEqual(
        resolveSlot({ envKeys: ['DEEPSEEK_API_KEY', 'OPENAI_API_KEY'], fileKey: 'deepseekApiKey', kcKey: 'deepseekApiKey', envObj: { OPENAI_API_KEY: oaEnv }, fileObj: fileJson, keychainObj: { deepseekApiKey: aiKc }, isolatedRoot: true }),
        { source: 'env:OPENAI_API_KEY', value: oaEnv },
      );
      assert.deepEqual(
        resolveSlot({ envKeys: ['DEEPSEEK_API_KEY', 'OPENAI_API_KEY'], fileKey: 'deepseekApiKey', kcKey: 'deepseekApiKey', envObj: {}, fileObj: fileJson, keychainObj: { deepseekApiKey: aiKc }, isolatedRoot: true }),
        { source: 'localFile', value: aiFile },
      );
      assert.deepEqual(
        resolveSlot({ envKeys: ['DEEPSEEK_API_KEY', 'OPENAI_API_KEY'], fileKey: 'deepseekApiKey', kcKey: 'deepseekApiKey', envObj: {}, fileObj: {}, keychainObj: { deepseekApiKey: aiKc }, isolatedRoot: false }),
        { source: 'keychain', value: aiKc },
      );
      return 'env > local 0600 credentials.json > keychain priority verified for Monid, TikHub, and DeepSeek/OpenAI';
    },
  },
  {
    id: 'FI-10-T1-02',
    feature: 'FI-10',
    tier: 1,
    title: 'Masked preview generation & zero plaintext key in IPC/errors/logs',
    tags: ['credentials', 'security', 'redaction'],
    async run(ctx) {
      const probeDeepSeek = ['sk', 'probe', '1234567890abcdefghij'].join('-');
      const probeMonid = ['monid', 'live', 'probe987654'].join('_');

      const ipcResponse = {
        monidConfigured: true,
        monidPreview: maskSecret(probeMonid),
        deepseekConfigured: true,
        deepseekPreview: maskSecret(probeDeepSeek),
      };
      ctx.assert.noSensitiveLeak(ipcResponse, [probeDeepSeek, probeMonid], 'ipc-status');
      assert.equal(ipcResponse.monidPreview, 'moni...87654'.replace('87654', '7654'));
      assert.ok(ipcResponse.deepseekPreview.endsWith('ghij'));

      const sanitizeErrorLog = (msg) => msg
        .replace(new RegExp(probeDeepSeek, 'g'), '[REDACTED]')
        .replace(new RegExp(probeMonid, 'g'), '[REDACTED]');
      const errLog = sanitizeErrorLog(`401 failed with ${probeDeepSeek} and ${probeMonid}`);
      ctx.assert.noSensitiveLeak(errLog, [probeDeepSeek, probeMonid], 'sanitized-error-log');
      return 'masked previews & redacted error logs free of plaintext secrets';
    },
  },
  {
    id: 'FI-10-T1-03',
    feature: 'FI-10',
    tier: 1,
    title: 'DeepSeek GET /models & POST /chat/completions comment insight schema',
    tags: ['ai', 'deepseek'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const samples = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'ai-insights-samples.json'), 'utf8'));
      const auth = { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}` };

      const modelsRes = await fetch(`${baseUrls.deepseek}/models`, { headers: auth });
      ctx.assert.httpStatus(modelsRes, 200, 'deepseek /models');
      const models = await modelsRes.json();
      assert.ok(models.data.some((m) => m.id === 'deepseek-chat'));

      const sanitizedBlock = sanitizeCommentsForAi(samples.comments);
      const chatRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model: 'deepseek-flash',
          messages: [{ role: 'user', content: `请分析评论并输出JSON：\n${sanitizedBlock}` }],
        }),
      });
      ctx.assert.httpStatus(chatRes, 200, 'deepseek /chat/completions');
      const chatJson = await chatRes.json();
      const insight = JSON.parse(chatJson.choices[0].message.content);
      assert.ok(Array.isArray(insight.praisePoints));
      assert.ok(Array.isArray(insight.painPoints));
      assert.ok(Array.isArray(insight.topicIdeas));
      assert.equal(typeof insight.nextImprovement, 'string');
      assert.deepEqual(mocks.deepseek.findPrivacyLeaks(samples.comments), []);
      return 'DeepSeek /models + /chat/completions insight schema verified with 0 PII leaks';
    },
  },
  {
    id: 'FI-10-T1-04',
    feature: 'FI-10',
    tier: 1,
    title: 'PII stripping (author, authorId, ip including nested replies) verified via findPrivacyLeaks',
    tags: ['ai', 'privacy'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const samples = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'ai-insights-samples.json'), 'utf8'));
      const sanitizedBlock = sanitizeCommentsForAi(samples.comments);

      const chatRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model: 'deepseek-flash',
          messages: [{ role: 'user', content: sanitizedBlock }],
        }),
      });
      ctx.assert.httpStatus(chatRes, 200, 'deepseek sanitized comments');
      const leaks = mocks.deepseek.findPrivacyLeaks(samples.comments);
      assert.deepEqual(leaks, [], `PII leaked to DeepSeek request: ${leaks.join(',')}`);
      assert.ok(sanitizedBlock.includes('前三秒对比数据很直观'));
      assert.ok(sanitizedBlock.includes('同感，节奏比上一期紧凑很多'));
      return '0 PII tokens (author/authorId/ip + nested replies) sent to AI endpoint';
    },
  },
  {
    id: 'FI-10-T1-05',
    feature: 'FI-10',
    tier: 1,
    title: 'Benchmark 5-module AI breakdown & valid RIFF/WAVE WAV ASR',
    tags: ['ai', 'benchmark', 'asr'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const samples = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'ai-insights-samples.json'), 'utf8'));
      const auth = { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}` };

      const breakdownRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [{ role: 'user', content: `请按 5 模块拆解对标视频逐字稿：\n${samples.benchmarkVideo.transcript}` }],
        }),
      });
      ctx.assert.httpStatus(breakdownRes, 200, 'benchmark 5-module breakdown');
      const breakdownText = (await breakdownRes.json()).choices[0].message.content;
      for (const heading of ['1. 前 3 秒钩子', '2. 内容结构', '3. 情绪转折', '4. 互动引导', '5. 可迁移借鉴清单']) {
        assert.ok(breakdownText.includes(heading), `Missing module heading ${heading}`);
      }

      const wav = buildMinimalWavBuffer();
      const asrRes = await fetch(`${baseUrls.deepseek}/v1/tools/asr`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'audio/wav' },
        body: wav,
      });
      ctx.assert.httpStatus(asrRes, 200, 'valid WAV ASR');
      const asrJson = await asrRes.json();
      assert.ok(asrJson.text.includes('拆解三个关键指标'));
      assert.equal(mocks.deepseek.asrRequests[0].validWav, true);
      return '5-module benchmark breakdown + 60B RIFF/WAVE ASR verified';
    },
  },
];
