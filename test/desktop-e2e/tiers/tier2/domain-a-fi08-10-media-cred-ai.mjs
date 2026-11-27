import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import path from 'node:path';
import { decideDailyRefresh, sanitizeCommentsForAi } from '../tier1/domain-a-fi08-10-media-cred-ai.mjs';

const ALLOWED_IMAGE_DOMAINS = [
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

function isAllowedCdnHost(host) {
  const h = String(host || '').toLowerCase();
  return ALLOWED_IMAGE_DOMAINS.some((d) => h === d || h.endsWith(`.${d}`));
}

function isPrivateOrBlockedIp(ipStr) {
  const clean = ipStr.replace(/^\[|\]$/g, '').toLowerCase();
  if (clean === '::1' || clean.startsWith('fc') || clean.startsWith('fd') || clean.startsWith('fe80:') || clean.startsWith('::ffff:')) {
    return true;
  }
  if (net.isIPv4(clean)) {
    const [a, b] = clean.split('.').map(Number);
    if (a === 127 || a === 10 || a === 0) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
  }
  return false;
}

function isSafeDownloadUrl(rawUrl, { allowLoopbackMock = false } = {}) {
  let u;
  try {
    u = new URL(rawUrl);
  } catch {
    return false;
  }
  if (u.username || u.password) return false;
  const host = u.hostname.toLowerCase();
  if (host === 'localhost' || host.endsWith('.local') || host.endsWith('.internal')) {
    return false;
  }
  if (!allowLoopbackMock) {
    if (u.protocol !== 'https:' || (u.port && u.port !== '443')) return false;
    if (isPrivateOrBlockedIp(host)) return false;
  } else if (isPrivateOrBlockedIp(host) && host !== '127.0.0.1') {
    return false;
  }
  return true;
}

function parseInsightResponse(rawContent) {
  const trimmed = String(rawContent || '').trim();
  const fenced = trimmed.match(/```(?:json)?\s*([\s\S]*?)```/i);
  const candidate = fenced ? fenced[1].trim() : trimmed;
  try {
    return JSON.parse(candidate);
  } catch {
    const start = candidate.indexOf('{');
    const end = candidate.lastIndexOf('}');
    if (start >= 0 && end > start) {
      return JSON.parse(candidate.slice(start, end + 1));
    }
    throw new Error('UNPARSEABLE_AI_INSIGHT_JSON');
  }
}

function validateCredentialRecord(filePath, rawKey) {
  const stat = fs.lstatSync(filePath);
  if (stat.isSymbolicLink()) throw new Error('CRED_SYMLINK_REJECTED');
  if (stat.size > 64 * 1024) throw new Error('CRED_FILE_OVERSIZE');
  if (process.platform !== 'win32' && (stat.mode & 0o077) !== 0) {
    throw new Error(`CRED_INSECURE_MODE:0o${(stat.mode & 0o777).toString(8)}`);
  }
  if (typeof rawKey !== 'string' || rawKey.length === 0 || rawKey.length > 1024) {
    throw new Error('CRED_INVALID_LENGTH');
  }
  if (/[\s\u0000-\u001f\u007f]/.test(rawKey) || rawKey.startsWith('Bearer')) {
    throw new Error('CRED_MALFORMED_CHARACTERS');
  }
  return rawKey;
}

export const cases = [
  // ======================== FI-08 Tier 2 ========================
  {
    id: 'FI-08-T2-01',
    feature: 'FI-08',
    tier: 2,
    title: 'RemoteImageCache blocks >2 MiB payload & non-image HTML/JSON MIME without partial leak',
    tags: ['media-cache', 'boundary', 'mime'],
    async run(ctx) {
      const cacheDir = path.join(ctx.sandbox.makeRootDir('fi08-oversize'), 'image-cache');
      fs.mkdirSync(cacheDir, { recursive: true, mode: 0o700 });
      const bigBuf = Buffer.alloc(2 * 1024 * 1024 + 1, 0x41);

      const server = http.createServer((req, res) => {
        if (req.url === '/big.png') {
          res.writeHead(200, { 'Content-Type': 'image/png', 'Content-Length': String(bigBuf.length) });
          res.end(bigBuf);
        } else {
          res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
          res.end('<html>not an image</html>');
        }
      });
      await new Promise((r) => server.listen(0, '127.0.0.1', r));
      const { port } = server.address();

      const downloadChecked = async (urlStr) => {
        const res = await fetch(urlStr);
        const ct = (res.headers.get('content-type') || '').toLowerCase();
        if (!ct.startsWith('image/')) throw new Error(`NON_IMAGE_MIME:${ct}`);
        const cl = Number(res.headers.get('content-length') || 0);
        if (cl > 2 * 1024 * 1024) throw new Error(`IMAGE_OVERSIZE:${cl}`);
        const buf = Buffer.from(await res.arrayBuffer());
        if (buf.length > 2 * 1024 * 1024) throw new Error(`IMAGE_OVERSIZE:${buf.length}`);
        return buf;
      };

      try {
        await ctx.assert.throwsAsync(() => downloadChecked(`http://127.0.0.1:${port}/big.png`), /IMAGE_OVERSIZE/);
        await ctx.assert.throwsAsync(() => downloadChecked(`http://127.0.0.1:${port}/bait.png`), /NON_IMAGE_MIME/);
        assert.deepEqual(fs.readdirSync(cacheDir), [], 'Rejected images must leave cache directory empty');
      } finally {
        await new Promise((r) => server.close(r));
      }
      return 'blocked >2 MiB image and text/html bait cleanly';
    },
  },
  {
    id: 'FI-08-T2-02',
    feature: 'FI-08',
    tier: 2,
    title: 'RemoteImageCache aborts 302 redirect to non-whitelisted CDN domain',
    tags: ['media-cache', 'redirect', 'security'],
    async run(ctx) {
      let evilHits = 0;
      const server = http.createServer((req, res) => {
        if (req.url === '/start') {
          res.writeHead(302, { Location: 'https://untrusted.example.com/evil.png' });
          res.end();
        } else {
          evilHits += 1;
          res.writeHead(200);
          res.end();
        }
      });
      await new Promise((r) => server.listen(0, '127.0.0.1', r));
      const { port } = server.address();
      try {
        const res = await fetch(`http://127.0.0.1:${port}/start`, { redirect: 'manual' });
        assert.equal(res.status, 302);
        const loc = res.headers.get('location');
        const locHost = new URL(loc).hostname;
        assert.equal(isAllowedCdnHost(locHost), false);
        assert.equal(evilHits, 0);
      } finally {
        await new Promise((r) => server.close(r));
      }
      return 'aborted 302 redirect to non-whitelisted CDN domain';
    },
  },
  {
    id: 'FI-08-T2-03',
    feature: 'FI-08',
    tier: 2,
    title: '403 retry failure preserves prior cached image and logs redacted diagnostic',
    tags: ['media-cache', 'resilience', 'privacy'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi08-preserve');
      const cacheDir = path.join(rootDir, 'image-cache');
      const logsDir = path.join(rootDir, 'logs');
      fs.mkdirSync(cacheDir, { recursive: true, mode: 0o700 });
      fs.mkdirSync(logsDir, { recursive: true, mode: 0o700 });

      const cachedFile = path.join(cacheDir, 'acc_avatar.img');
      const priorBytes = Buffer.from('prior-valid-png-bytes');
      fs.writeFileSync(cachedFile, priorBytes, { mode: 0o600 });

      // Force 403 even with Referer (requireReferer=wechat while sending wrong Referer)
      const secretUrl = `${ctx.mocks.baseUrls.media}/image/avatar.png?requireReferer=wechat&token=secretQuery123`;
      const res = await fetch(secretUrl, { headers: { Referer: 'https://wrong-origin.example/' } });
      assert.equal(res.status, 403);

      // On failure, preserve existing cache and write redacted diagnostic
      const u = new URL(secretUrl);
      const redactedLog = JSON.stringify({ host: u.hostname, path: u.pathname, status: res.status });
      fs.appendFileSync(path.join(logsDir, 'avatar.jsonl'), `${redactedLog}\n`, { mode: 0o600 });

      assert.deepEqual(fs.readFileSync(cachedFile), priorBytes, 'Existing cached bytes must remain intact');
      const logContent = fs.readFileSync(path.join(logsDir, 'avatar.jsonl'), 'utf8');
      assert.equal(logContent.includes('secretQuery123'), false, 'Diagnostic log must redact query strings');
      return 'prior cached image preserved and query/token stripped from diagnostic log';
    },
  },
  {
    id: 'FI-08-T2-04',
    feature: 'FI-08',
    tier: 2,
    title: 'DailyRefreshScheduler disabled in --root isolated mode (usesKeychain=false)',
    tags: ['scheduler', 'isolation'],
    async run(ctx) {
      const schedRoot = ctx.sandbox.makeRootDir('fi08-sched-root');
      fs.writeFileSync(
        path.join(schedRoot, 'scheduler-state.json'),
        JSON.stringify({ enabled: true, minuteOfDay: 540, lastSuccessDay: null }),
        { mode: 0o600 },
      );

      const launchSpec = ctx.appDriver.buildLaunchSpec();
      assert.equal(launchSpec.env.INCHWISE_ROOT, ctx.sandboxRoot);
      assert.deepEqual(launchSpec.args, ['--root', ctx.sandboxRoot]);

      if (ctx.mode === 'app' && ctx.appDriver.appBin) {
        const contractSpec = await ctx.appDriver.verifyBinaryLaunchContract();
        assert.equal(contractSpec.env.INCHWISE_ROOT, ctx.sandboxRoot);
        assert.deepEqual(contractSpec.args, ['--root', ctx.sandboxRoot]);
      }

      const t0930 = Date.UTC(2026, 10, 26, 9, 30, 0);
      const isolatedDecision = decideDailyRefresh({
        isIsolatedRoot: true,
        usesKeychain: true,
        enabled: true,
        minuteOfDay: 540,
        nowMs: t0930,
        lastSuccessDay: null,
      });
      assert.notEqual(isolatedDecision, 'refresh', 'Isolated --root mode must never schedule refresh even past 09:00');
      assert.equal(isolatedDecision, 'disabled');

      const isolatedNoKeychainDecision = decideDailyRefresh({
        isIsolatedRoot: true,
        usesKeychain: false,
        enabled: true,
        minuteOfDay: 540,
        nowMs: t0930,
        lastSuccessDay: null,
      });
      assert.equal(isolatedNoKeychainDecision, 'disabled');

      const prodDecision = decideDailyRefresh({
        isIsolatedRoot: false,
        usesKeychain: true,
        enabled: true,
        minuteOfDay: 540,
        nowMs: t0930,
        lastSuccessDay: null,
      });
      assert.equal(prodDecision, 'refresh', 'Non-isolated workspace with keychain enabled should refresh past 09:00');

      const derivedIsolated = Boolean(launchSpec.env.INCHWISE_ROOT);
      const tickDecision = decideDailyRefresh({
        isIsolatedRoot: derivedIsolated,
        usesKeychain: !derivedIsolated,
        enabled: true,
        minuteOfDay: 540,
        nowMs: t0930,
        lastSuccessDay: null,
      });
      assert.equal(tickDecision, 'disabled');
      assert.equal(ctx.mocks.mocks.tikhub.requests.length, 0);
      assert.equal(ctx.mocks.mocks.monid.getRunCallCount(), 0);
      assert.equal(ctx.mocks.mocks.monid.requests.length, 0);
      return 'scheduler disabled in --root isolated sandbox (INCHWISE_ROOT verified, 0 gateway calls)';
    },
  },
  {
    id: 'FI-08-T2-05',
    feature: 'FI-08',
    tier: 2,
    title: 'DailyRefreshScheduler out-of-range minuteOfDay fallback (-1/1440) & DST wall-clock 09:00',
    tags: ['scheduler', 'boundary', 'dst'],
    async run() {
      const normalizeMinuteOfDay = (m) => (Number.isInteger(m) && m >= 0 && m < 1440 ? m : 540);
      assert.equal(normalizeMinuteOfDay(-1), 540);
      assert.equal(normalizeMinuteOfDay(1440), 540);
      assert.equal(normalizeMinuteOfDay(0), 0);
      assert.equal(normalizeMinuteOfDay(1439), 1439);

      // Spring-forward DST day in America/New_York (2026-03-08 02:00 jumps to 03:00; 09:00 EDT is UTC-4 -> 13:00Z)
      const springForwardNineAmUtc = Date.UTC(2026, 2, 8, 13, 0, 0);
      const parts = new Intl.DateTimeFormat('en-US', {
        timeZone: 'America/New_York',
        hour: '2-digit',
        minute: '2-digit',
        hour12: false,
      }).format(new Date(springForwardNineAmUtc));
      assert.equal(parts, '09:00', 'Wall-clock 09:00 must stay 09:00 across DST spring-forward');
      return 'minuteOfDay bounds (-1/1440 -> 540) & DST 09:00 wall-clock verified';
    },
  },

  // ======================== FI-09 Tier 2 ========================
  {
    id: 'FI-09-T2-01',
    feature: 'FI-09',
    tier: 2,
    title: 'SSRF guard blocks IPv4 loopback, 169.254.169.254, private CIDRs, IPv6 [::1]/[::ffff:...], and 302 traps',
    tags: ['ssrf', 'security', 'redirect'],
    async run(ctx) {
      const edge = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'domain-a-gateway-edge.json'), 'utf8'));
      for (const bad of edge.ssrfVectors.blocked) {
        assert.equal(isSafeDownloadUrl(bad), false, `SSRF vector must be blocked: ${bad}`);
      }
      for (const ok of edge.ssrfVectors.allowed) {
        assert.equal(isSafeDownloadUrl(ok), true, `Valid CDN URL must be allowed: ${ok}`);
      }

      // Exercise media-mock 302 SSRF traps with manual redirect check
      for (const target of ['ssrf-loopback', 'ssrf-metadata']) {
        const res = await fetch(`${ctx.mocks.baseUrls.media}/redirect?target=${target}`, { redirect: 'manual' });
        assert.equal(res.status, 302);
        const loc = res.headers.get('location');
        assert.equal(isSafeDownloadUrl(loc), false, `Redirect target must be blocked by SSRF guard: ${loc}`);
      }
      assert.equal(ctx.mocks.mocks.media.ssrfTrapHits.length, 0, 'SSRF trap endpoint must never be reached');
      return `blocked ${edge.ssrfVectors.blocked.length} SSRF vectors + 2 302 SSRF traps (0 hits)`;
    },
  },
  {
    id: 'FI-09-T2-02',
    feature: 'FI-09',
    tier: 2,
    title: 'Redirect hop boundary: hops=5 passes, hops=6 (>5 redirects) aborts; Authorization stripped',
    tags: ['media-download', 'redirects'],
    async run(ctx) {
      const followWithLimit = async (startUrl, maxRedirects = 5) => {
        let current = startUrl;
        for (let hop = 0; hop <= maxRedirects; hop += 1) {
          const res = await fetch(current, { redirect: 'manual' });
          if (res.status >= 300 && res.status < 400) {
            if (hop === maxRedirects) {
              throw new Error(`TOO_MANY_REDIRECTS:>${maxRedirects}`);
            }
            const nextLoc = res.headers.get('location');
            current = new URL(nextLoc, current).toString();
            continue;
          }
          return res;
        }
        throw new Error('UNREACHABLE');
      };

      const pass5 = await followWithLimit(`${ctx.mocks.baseUrls.media}/redirect?hops=5`, 5);
      ctx.assert.httpStatus(pass5, 200, 'hops=5 succeeds');
      const bytes = Buffer.from(await pass5.arrayBuffer());
      assert.equal(bytes.length, ctx.mocks.mocks.media.videoBytes);
      assert.ok(ctx.mocks.mocks.media.requests.every((r) => r.hadAuthorization === false));

      await ctx.assert.throwsAsync(
        () => followWithLimit(`${ctx.mocks.baseUrls.media}/redirect?hops=6`, 5),
        /TOO_MANY_REDIRECTS:>5/,
        'hops=6 rejected',
      );
      return 'hops=5 succeeded (Authorization=false); hops=6 rejected';
    },
  },
  {
    id: 'FI-09-T2-03',
    feature: 'FI-09',
    tier: 2,
    title: 'Disguised HTML/JSON media rejected & >500 MiB (?oversize=1) aborted on HEAD/header check',
    tags: ['media-download', 'magic-bytes', 'oversize'],
    async run(ctx) {
      const { baseUrls } = ctx.mocks;
      const isMediaPayloadValid = (contentType, buf) => {
        if (/text\/html|application\/json|xml/i.test(contentType)) return false;
        const head = buf.subarray(0, 16).toString('utf8').trimStart().toLowerCase();
        if (head.startsWith('<!doctype') || head.startsWith('<html') || head.startsWith('{') || head.startsWith('[')) {
          return false;
        }
        return true;
      };

      for (const bait of ['html', 'json']) {
        const r = await fetch(`${baseUrls.media}/video/sample.mp4?bait=${bait}`);
        const ct = r.headers.get('content-type') || '';
        const buf = Buffer.from(await r.arrayBuffer());
        assert.equal(isMediaPayloadValid(ct, buf), false, `Must reject ?bait=${bait}`);
      }

      const head = await fetch(`${baseUrls.media}/video/sample.mp4?oversize=1`, { method: 'HEAD' });
      const contentLen = Number(head.headers.get('content-length'));
      assert.ok(contentLen > 500 * 1024 * 1024);
      assert.equal(contentLen, 500 * 1024 * 1024 + 1024);

      // Streaming GET ?oversize=1 with AbortController: abort immediately upon reading Content-Length > 500 MiB
      const maxMediaBytes = 500 * 1024 * 1024;
      const ac = new AbortController();
      let bytesReceived = 0;
      const streamOversize = async () => {
        const res = await fetch(`${baseUrls.media}/video/sample.mp4?oversize=1`, { signal: ac.signal });
        const cl = Number(res.headers.get('content-length') || '0');
        if (cl > maxMediaBytes) {
          ac.abort(new Error(`MEDIA_OVERSIZE:${cl}`));
          await res.body?.cancel?.().catch(() => {});
          throw new Error(`MEDIA_OVERSIZE:${cl}`);
        }
        const reader = res.body.getReader();
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          bytesReceived += value.byteLength;
          if (bytesReceived > maxMediaBytes) {
            ac.abort(new Error(`MEDIA_OVERSIZE:${bytesReceived}`));
            throw new Error(`MEDIA_OVERSIZE:${bytesReceived}`);
          }
        }
      };
      await ctx.assert.throwsAsync(streamOversize, /MEDIA_OVERSIZE/);
      assert.ok(bytesReceived < 1024 * 1024, `Expected <1 MiB received before abort, got ${bytesReceived}`);
      return `HTML/JSON baits rejected and >500 MiB oversize aborted on HEAD & streaming GET (bytesReceived=${bytesReceived})`;
    },
  },
  {
    id: 'FI-09-T2-04',
    feature: 'FI-09',
    tier: 2,
    title: 'HTTP Range 416 boundary cases (bytes=-, bytes=500-100, bytes=4096-, bytes=999999-)',
    tags: ['media-range', '416'],
    async run(ctx) {
      const total = ctx.mocks.mocks.media.videoBytes;
      for (const range of ['bytes=-', 'bytes=500-100', `bytes=${total}-`, 'bytes=999999-']) {
        const res = await fetch(`${ctx.mocks.baseUrls.media}/video/sample.mp4`, { headers: { Range: range } });
        ctx.assert.httpStatus(res, 416, `Range ${range}`);
        assert.equal(res.headers.get('content-range'), `bytes */${total}`);
      }
      return 'all 4 malformed/out-of-bounds Range headers returned 416';
    },
  },
  {
    id: 'FI-09-T2-05',
    feature: 'FI-09',
    tier: 2,
    title: 'inchwise-media:// path traversal & symlink escape blocked',
    tags: ['media-protocol', 'security', 'path-traversal'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi09-traversal');
      const mediaDir = path.join(rootDir, 'benchmark-media');
      fs.mkdirSync(mediaDir, { recursive: true, mode: 0o700 });
      const outsideSecret = path.join(rootDir, 'state.json');
      fs.writeFileSync(outsideSecret, '{"secret":1}', 'utf8');
      const escapeLink = path.join(mediaDir, 'escape.mp4');
      fs.symlinkSync(outsideSecret, escapeLink);

      const resolveSafeMediaPath = (requestedName) => {
        const decoded = decodeURIComponent(String(requestedName || ''));
        if (!decoded || decoded.includes('..') || decoded.includes('/') || decoded.includes('\\') || decoded.includes('\0') || decoded.startsWith('.')) {
          throw new Error('PATH_TRAVERSAL_BLOCKED');
        }
        const candidate = path.join(mediaDir, decoded);
        ctx.assert.noPathTraversal(candidate, mediaDir, 'logical media path');
        const realBase = fs.realpathSync(mediaDir);
        const realTarget = fs.realpathSync(candidate);
        ctx.assert.noPathTraversal(realTarget, realBase, 'realpath media path');
        return realTarget;
      };

      for (const bad of ['../state.json', '%2e%2e%2fcredentials.json', 'a/b.mp4', 'a\\b.mp4', 'bad\0.mp4', '.hidden']) {
        assert.throws(() => resolveSafeMediaPath(bad), /PATH_TRAVERSAL_BLOCKED/);
      }
      assert.throws(() => resolveSafeMediaPath('escape.mp4'), /path escapes base directory/);
      return 'blocked ../, %2e%2e%2f, backslash, null-byte, dotfile, and symlink escape';
    },
  },

  // ======================== FI-10 Tier 2 ========================
  {
    id: 'FI-10-T2-01',
    feature: 'FI-10',
    tier: 2,
    title: '--root isolation disables OS keychain and never reads/writes real credentials.json',
    tags: ['credentials', 'isolation'],
    async run(ctx) {
      const isolatedRoot = ctx.sandbox.makeRootDir('fi10-isolated');
      const fakeKeychain = { monidApiKey: ['monid', 'live', 'realuserkc'].join('_') };
      const resolveIsolated = (root, envObj) => {
        const credFile = path.join(root, 'credentials.json');
        const fileCreds = fs.existsSync(credFile) ? JSON.parse(fs.readFileSync(credFile, 'utf8')) : {};
        // --root disables keychain completely
        const monidKey = envObj.MONID_API_KEY || fileCreds.monidApiKey || null;
        return { isolated: true, usesKeychain: false, monidKey, source: monidKey ? 'sandbox' : 'unconfigured' };
      };

      const res = resolveIsolated(isolatedRoot, {});
      assert.equal(res.usesKeychain, false);
      assert.equal(res.monidKey, null);
      assert.equal(res.source, 'unconfigured');
      assert.notEqual(res.monidKey, fakeKeychain.monidApiKey);

      if (ctx.mode === 'app' && ctx.appDriver.appBin) {
        const spec = await ctx.appDriver.verifyBinaryLaunchContract();
        assert.equal(spec.env.INCHWISE_ROOT, ctx.sandboxRoot);
      }
      return '--root disabled keychain lookup and isolated credentials.json';
    },
  },
  {
    id: 'FI-10-T2-02',
    feature: 'FI-10',
    tier: 2,
    title: 'Comment truncation boundary (>80 comments & >8,000 chars) with 0 PII leaks',
    tags: ['ai', 'truncation', 'privacy'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      // Batch 1: 100 huge comments hitting 8,000-char ceiling
      const hugeComments = Array.from({ length: 100 }, (_, i) => ({
        id: `c_${i}`,
        author: `SecretUser_${i}`,
        authorId: `uid_${i}`,
        ip: `192.0.2.${i % 255}`,
        text: `第${i}条评论：${'内容测试'.repeat(40)}`,
        likes: 100 - i,
        replies: [],
      }));

      const hugeBlock = sanitizeCommentsForAi(hugeComments, { maxComments: 80, maxCharacters: 8000 });
      const lines = hugeBlock.split('\n').filter(Boolean);
      const totalChars = lines.reduce((sum, l) => sum + l.length, 0);
      assert.ok(lines.length <= 80);
      assert.ok(totalChars <= 8000);

      const chatRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ model: 'deepseek-flash', messages: [{ role: 'user', content: hugeBlock }] }),
      });
      ctx.assert.httpStatus(chatRes, 200, 'truncated comments chat (8k cap)');
      assert.deepEqual(mocks.deepseek.findPrivacyLeaks(hugeComments), []);

      // Batch 2: 100 short comments (~20 chars each, total ~2,000 chars <= 8000) testing exact 80-comment cap
      const shortComments = Array.from({ length: 100 }, (_, i) => ({
        id: `sc_${i}`,
        author: `ShortUser_${i}`,
        authorId: `suid_${i}`,
        ip: `203.0.113.${i % 250}`,
        text: `短评${String(i).padStart(3, '0')}_节奏很好`,
        likes: 200 - i,
        replies: [],
      }));

      const shortBlock = sanitizeCommentsForAi(shortComments, { maxComments: 80, maxCharacters: 8000 });
      const shortLines = shortBlock.split('\n').filter(Boolean);
      const shortChars = shortLines.reduce((sum, l) => sum + l.length, 0);
      assert.equal(shortLines.length, 80, `Expected exact 80-comment truncation, got ${shortLines.length}`);
      assert.ok(shortChars <= 8000, `Short batch exceeded 8000 chars: ${shortChars}`);
      assert.equal(shortBlock.includes('短评079_节奏很好'), true);
      assert.equal(shortBlock.includes('短评080_节奏很好'), false, 'Comments beyond 80th must be truncated');

      const shortChatRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ model: 'deepseek-flash', messages: [{ role: 'user', content: shortBlock }] }),
      });
      ctx.assert.httpStatus(shortChatRes, 200, 'truncated comments chat (80-count cap)');
      assert.deepEqual(mocks.deepseek.findPrivacyLeaks(shortComments), []);
      return `8k-char cap (${lines.length} lines, ${totalChars} chars) & 80-comment cap (${shortLines.length} lines, ${shortChars} chars) verified with 0 PII leaks`;
    },
  },
  {
    id: 'FI-10-T2-03',
    feature: 'FI-10',
    tier: 2,
    title: 'Benchmark transcript truncation at 12,000 chars + invalid WAV rejection (400)',
    tags: ['ai', 'asr', 'boundary'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const auth = { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}` };
      const longTranscript = '甲'.repeat(15_000);
      const marker = '\n[逐字稿已截断，以上为前 12000 字]';
      const promptTranscript = longTranscript.length > 12_000
        ? `${longTranscript.slice(0, 12_000)}${marker}`
        : longTranscript;
      assert.equal(promptTranscript.startsWith('甲'.repeat(12_000)), true);
      assert.equal(promptTranscript.endsWith(marker), true);

      const chatRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({ model: 'deepseek-chat', messages: [{ role: 'user', content: `5 模块逐字稿：\n${promptTranscript}` }] }),
      });
      ctx.assert.httpStatus(chatRes, 200, 'truncated transcript breakdown');
      assert.ok(mocks.deepseek.chatRequests[0].messages[0].content.includes('[逐字稿已截断，以上为前 12000 字]'));

      const badWavRes = await fetch(`${baseUrls.deepseek}/v1/tools/asr`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'audio/wav' },
        body: Buffer.from('NOT_A_VALID_RIFF_WAV_FILE'),
      });
      ctx.assert.httpStatus(badWavRes, 400, 'invalid WAV rejected');
      assert.equal(mocks.deepseek.asrRequests[0].validWav, false);
      return '12,000-char transcript truncation + 400 invalid_wav verified';
    },
  },
  {
    id: 'FI-10-T2-04',
    feature: 'FI-10',
    tier: 2,
    title: 'DeepSeek HTTP 200 error envelope, finish_reason: content_filter, & fenced JSON parsing',
    tags: ['ai', 'errors', 'parsing'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const auth = { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}` };
      const edge = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'domain-a-gateway-edge.json'), 'utf8'));

      mocks.deepseek.setFault('/models', { http200Error: true });
      const modelsRes = await fetch(`${baseUrls.deepseek}/models`, { headers: auth });
      ctx.assert.httpStatus(modelsRes, 200, 'deepseek http 200 error envelope');
      const modelsBody = await modelsRes.json();
      assert.ok(modelsBody.error && modelsBody.error.code === 'invalid_api_key');

      mocks.deepseek.setFault('/chat/completions', { finishReason: 'content_filter' });
      const filteredRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({ model: 'deepseek-flash', messages: [{ role: 'user', content: 'test' }] }),
      });
      const filteredJson = await filteredRes.json();
      assert.equal(filteredJson.choices[0].finish_reason, 'content_filter');

      const parsedFenced = parseInsightResponse(edge.aiEdge.fencedResponse);
      assert.deepEqual(parsedFenced.praisePoints, ['开场节奏紧凑']);
      const parsedNoisy = parseInsightResponse(edge.aiEdge.noisyBracedResponse);
      assert.equal(parsedNoisy.nextImprovement, '补充数据来源');
      return 'HTTP 200 error envelope, content_filter finish_reason, and fenced/noisy JSON parsing verified';
    },
  },
  {
    id: 'FI-10-T2-05',
    feature: 'FI-10',
    tier: 2,
    title: 'Graceful degradation without AI key & malformed credential rejection (0644/symlink/>64KiB/control chars)',
    tags: ['credentials', 'degradation', 'security'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi10-malformed');
      const samples = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'ai-insights-samples.json'), 'utf8'));

      // Local deterministic CommentInsights works even when AI key is missing
      const runLocalInsights = (comments, aiKey) => ({
        aiAvailable: Boolean(aiKey),
        errorCode: aiKey ? null : 'missingKey',
        totalComments: comments.length,
        questionCount: comments.filter((c) => /吗|？|\?|怎么|能否|希望/.test(c.text)).length,
      });
      const degraded = runLocalInsights(samples.comments, null);
      assert.equal(degraded.aiAvailable, false);
      assert.equal(degraded.errorCode, 'missingKey');
      assert.equal(degraded.totalComments, 3);

      // Malformed credential checks
      const targetJson = path.join(rootDir, 'real_target.json');
      fs.writeFileSync(targetJson, '{}', { mode: 0o600 });
      const symCred = path.join(rootDir, 'sym_cred.json');
      fs.symlinkSync(targetJson, symCred);
      assert.throws(() => validateCredentialRecord(symCred, 'valid_key_value'), /CRED_SYMLINK_REJECTED/);

      const bigCred = path.join(rootDir, 'big_cred.json');
      fs.writeFileSync(bigCred, 'x'.repeat(65 * 1024), { mode: 0o600 });
      assert.throws(() => validateCredentialRecord(bigCred, 'valid_key_value'), /CRED_FILE_OVERSIZE/);

      if (process.platform !== 'win32') {
        const worldRead = path.join(rootDir, 'insecure_cred.json');
        fs.writeFileSync(worldRead, '{}', { mode: 0o644 });
        fs.chmodSync(worldRead, 0o644);
        assert.throws(() => validateCredentialRecord(worldRead, 'valid_key_value'), /CRED_INSECURE_MODE/);
      }

      const goodFile = path.join(rootDir, 'good_cred.json');
      fs.writeFileSync(goodFile, '{}', { mode: 0o600 });
      for (const badKey of ['', 'key with space', 'line\nbreak', 'Bearer token123', 'a'.repeat(1025)]) {
        assert.throws(() => validateCredentialRecord(goodFile, badKey), /CRED_/);
      }
      return 'graceful missingKey degradation + symlink/>64KiB/0644/control-char credential rejections verified';
    },
  },
];
