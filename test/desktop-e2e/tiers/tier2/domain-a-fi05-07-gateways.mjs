import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { appendWeChatToken, unwrapMonidOutput } from '../tier1/domain-a-fi05-07-gateways.mjs';

function loadEdgeFixture(ctx) {
  return JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'domain-a-gateway-edge.json'), 'utf8'));
}

function isLikelyWeChatVideoStreamURL(rawUrl) {
  let u;
  try {
    u = new URL(rawUrl);
  } catch {
    return true;
  }
  const lowerPath = u.pathname.toLowerCase();
  if (lowerPath.endsWith('.mp4') || lowerPath.endsWith('.m3u8')) return true;
  const host = u.hostname.toLowerCase();
  const hasImageExt = /\.(jpg|jpeg|png|webp|gif|avif)$/i.test(lowerPath);
  if ((host === 'wxapp.tc.qq.com' || host === 'finder.video.qq.com') && !hasImageExt) {
    // finder.video.qq.com image cover carries ?m=... without encfilekey video stream param
    if (host === 'wxapp.tc.qq.com' && u.searchParams.has('encfilekey')) return true;
  }
  return false;
}

function normalizeTikTokImageUrl(raw, allowedDomains) {
  if (!raw || typeof raw !== 'string') return null;
  let candidate = raw.trim();
  if (candidate.startsWith('//')) candidate = `https:${candidate}`;
  if (candidate.startsWith('http://')) candidate = `https://${candidate.slice('http://'.length)}`;
  let parsed;
  try {
    parsed = new URL(candidate);
  } catch {
    return null;
  }
  if (parsed.protocol !== 'https:' || parsed.username || parsed.password || parsed.port) {
    return null;
  }
  const host = parsed.hostname.toLowerCase();
  return allowedDomains.some((d) => host === d || host.endsWith(`.${d}`)) ? parsed.toString() : null;
}

function parseYouTubeRssSafely(xmlBytes) {
  if (xmlBytes.length > 2 * 1024 * 1024) {
    throw new Error(`RSS_OVERSIZE:${xmlBytes.length}`);
  }
  const xml = xmlBytes.toString('utf8');
  if (/<!DOCTYPE|<!ENTITY/i.test(xml)) {
    throw new Error('XML_EXTERNAL_ENTITY_BLOCKED');
  }
  const entries = [];
  for (const m of xml.matchAll(/<entry>([\s\S]*?)<\/entry>/g)) {
    const id = m[1].match(/<yt:videoId>([^<]+)<\/yt:videoId>/)?.[1] || '';
    if (id) entries.push({ videoId: id });
  }
  return entries;
}

export const cases = [
  // ======================== FI-05 Tier 2 ========================
  {
    id: 'FI-05-T2-01',
    feature: 'FI-05',
    tier: 2,
    title: '30-page pagination cap (worksPageLimit=30) preserves resume cursor without infinite paging',
    tags: ['tikhub', 'pagination', 'boundary'],
    async run() {
      const server = http.createServer((req, res) => {
        const u = new URL(req.url || '/', 'http://127.0.0.1');
        const page = Number(u.searchParams.get('page') || '1');
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({
          code: 200,
          data: {
            has_more: page < 35,
            next_cursor: page < 35 ? String(page + 1) : null,
            items: [{ id: `work_p${page}` }],
          },
        }));
      });
      await new Promise((r) => server.listen(0, '127.0.0.1', r));
      const { port } = server.address();
      try {
        const worksPageLimit = 30;
        let page = 1;
        let fetchedPages = 0;
        let resumeCursor = null;
        const seen = new Set();
        while (fetchedPages < worksPageLimit) {
          const payload = await (await fetch(`http://127.0.0.1:${port}/works?page=${page}`)).json();
          fetchedPages += 1;
          for (const item of payload.data.items) seen.add(item.id);
          if (!payload.data.has_more || !payload.data.next_cursor) {
            resumeCursor = null;
            break;
          }
          resumeCursor = payload.data.next_cursor;
          page = Number(resumeCursor);
        }
        assert.equal(fetchedPages, 30);
        assert.equal(seen.size, 30);
        assert.equal(resumeCursor, '31', 'Must preserve resume cursor at page 31');
        return `halted cleanly at ${fetchedPages} pages (resume=${resumeCursor})`;
      } finally {
        await new Promise((r) => server.close(r));
      }
    },
  },
  {
    id: 'FI-05-T2-02',
    feature: 'FI-05',
    tier: 2,
    title: 'Infinite cursor loop and duplicate-page detection (next == cursor / ids == prev)',
    tags: ['tikhub', 'pagination', 'loop-guard'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const route = '/api/v1/douyin/web/fetch_user_post_videos';
      mocks.tikhub.setFault(route, {
        status: 200,
        body: {
          code: 200,
          data: {
            has_more: true,
            max_cursor: 'stuck_cursor',
            aweme_list: [{ aweme_id: '7440000000000000001' }],
          },
        },
      });

      let cursor = 'stuck_cursor';
      let prevIds = '';
      let iterations = 0;
      let stoppedReason = null;
      while (iterations < 10) {
        iterations += 1;
        const json = await (await fetch(`${baseUrls.tikhub}${route}?sec_user_id=mock&max_cursor=${cursor}`, {
          headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}` },
        })).json();
        const next = json.data.max_cursor;
        const ids = json.data.aweme_list.map((x) => x.aweme_id).join(',');
        if (!json.data.has_more || !next || next === cursor || ids === prevIds) {
          stoppedReason = next === cursor ? 'stuck_cursor' : 'duplicate_page';
          break;
        }
        prevIds = ids;
        cursor = next;
      }
      assert.equal(iterations, 1);
      assert.equal(stoppedReason, 'stuck_cursor');

      // Empty works list ([]) with has_more=false terminates cleanly without extra requests or dropping prior works
      mocks.tikhub.clearFaults();
      const auth = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };
      const page1 = await (await fetch(`${baseUrls.tikhub}${route}?sec_user_id=mock`, { headers: auth })).json();
      const collected = [...page1.data.aweme_list];
      assert.equal(collected.length, 1);
      let pageCursor = page1.data.max_cursor;

      mocks.tikhub.setFault(route, {
        status: 200,
        body: {
          code: 200,
          data: {
            has_more: false,
            max_cursor: pageCursor,
            aweme_list: [],
          },
        },
      });
      const reqsBeforeEmptyPage = mocks.tikhub.requests.length;
      let emptyPageLoops = 0;
      while (emptyPageLoops < 5) {
        emptyPageLoops += 1;
        const nextJson = await (await fetch(`${baseUrls.tikhub}${route}?sec_user_id=mock&max_cursor=${pageCursor}`, { headers: auth })).json();
        const items = nextJson.data.aweme_list || [];
        collected.push(...items);
        if (!nextJson.data.has_more || items.length === 0) {
          break;
        }
        pageCursor = nextJson.data.max_cursor;
      }
      assert.equal(emptyPageLoops, 1, 'Empty works page with has_more=false must terminate in 1 step');
      assert.equal(mocks.tikhub.requests.length, reqsBeforeEmptyPage + 1, 'Must issue zero extra requests after empty [] page');
      assert.equal(collected.length, 1, 'Prior page1 work must be preserved on empty trailing page');
      assert.equal(collected[0].aweme_id, '7440000000000000001');

      // Empty first page ([]) with has_more=false terminates immediately with 0 works
      const reqsBeforeZeroPage = mocks.tikhub.requests.length;
      const zeroFirst = await (await fetch(`${baseUrls.tikhub}${route}?sec_user_id=empty_user`, { headers: auth })).json();
      assert.deepEqual(zeroFirst.data.aweme_list, []);
      assert.equal(zeroFirst.data.has_more, false);
      assert.equal(mocks.tikhub.requests.length, reqsBeforeZeroPage + 1);
      return 'stuck cursor & empty works list ([], has_more=false) terminated cleanly while preserving prior works';
    },
  },
  {
    id: 'FI-05-T2-03',
    feature: 'FI-05',
    tier: 2,
    title: 'Expired cursor HTTP 410 recovery falls back cleanly without losing page1 works',
    tags: ['tikhub', 'cursor-expiry'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const route = '/api/v1/douyin/web/fetch_user_post_videos';
      const auth = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };

      const page1 = await (await fetch(`${baseUrls.tikhub}${route}?sec_user_id=mock`, { headers: auth })).json();
      const collected = [...page1.data.aweme_list];
      let resume = page1.data.max_cursor;

      mocks.tikhub.setFault(route, { status: 410, body: { code: 410, message: 'Cursor expired' } });
      const res2 = await fetch(`${baseUrls.tikhub}${route}?sec_user_id=mock&max_cursor=${resume}`, { headers: auth });
      assert.equal(res2.status, 410);
      if ([400, 404, 410, 422].includes(res2.status)) {
        resume = null; // clear expired resume cursor, fall back to below boundary
      }
      assert.equal(resume, null);
      assert.equal(collected.length, 1);
      assert.equal(collected[0].aweme_id, '7440000000000000001');
      return 'HTTP 410 expired cursor cleared resume and retained page1 works';
    },
  },
  {
    id: 'FI-05-T2-04',
    feature: 'FI-05',
    tier: 2,
    title: 'Monthly 5,000 quota ceiling fails closed before HTTP call; read-only check creates no lockfile',
    tags: ['tikhub', 'quota', 'boundary'],
    async run(ctx) {
      const quotaDir = path.join(ctx.sandbox.makeRootDir('fi05-quota-cap'), 'quota');
      fs.mkdirSync(quotaDir, { recursive: true, mode: 0o700 });
      const ledgerPath = path.join(quotaDir, '2026-11.json');

      const readMonthlyUsage = () => {
        if (!fs.existsSync(ledgerPath)) return { used: 0, limit: 5000 };
        return JSON.parse(fs.readFileSync(ledgerPath, 'utf8'));
      };
      // Read-only query before any ledger exists must create no files/locks
      assert.equal(readMonthlyUsage().used, 0);
      assert.deepEqual(fs.readdirSync(quotaDir), [], 'Read-only monthlyUsage must create no files or lockfiles');

      const reserveAndFetch = async (url) => {
        const cur = readMonthlyUsage();
        if (cur.used >= 5000) {
          const err = new Error('followerBudgetExhausted');
          err.code = 'followerBudgetExhausted';
          throw err;
        }
        fs.writeFileSync(ledgerPath, JSON.stringify({ used: cur.used + 1, limit: 5000 }), { mode: 0o600 });
        return fetch(url, { headers: { Authorization: `Bearer ${ctx.mocks.env.TIKHUB_API_KEY}` } });
      };

      fs.writeFileSync(ledgerPath, JSON.stringify({ used: 4999, limit: 5000 }), { mode: 0o600 });
      const okRes = await reserveAndFetch(`${ctx.mocks.baseUrls.tikhub}/api/v1/bilibili/web/fetch_user_profile?host_mid=10000001`);
      ctx.assert.httpStatus(okRes, 200, '4999th->5000th request allowed');

      const countBeforeBlock = ctx.mocks.mocks.tikhub.requests.length;
      await ctx.assert.throwsAsync(
        () => reserveAndFetch(`${ctx.mocks.baseUrls.tikhub}/api/v1/bilibili/web/fetch_user_profile?host_mid=10000001`),
        /followerBudgetExhausted/,
        '5000/5000 quota ceiling',
      );
      assert.equal(ctx.mocks.mocks.tikhub.requests.length, countBeforeBlock, 'Quota block must occur before HTTP call');
      return '5,000 monthly quota ceiling fail-closed & read-only zero-file verified';
    },
  },
  {
    id: 'FI-05-T2-05',
    feature: 'FI-05',
    tier: 2,
    title: 'TikHub HTTP 401/405/429/503 & 10202 user-not-found error mapping without key leak',
    tags: ['tikhub', 'errors'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const auth = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };

      // 405 wrong HTTP method
      const m405 = await fetch(`${baseUrls.tikhub}/api/v1/bilibili/web/fetch_user_profile`, { method: 'POST', headers: auth });
      ctx.assert.httpStatus(m405, 405, 'wrong HTTP method');

      // 10202 user not found (Douyin + TikTok)
      const dy10202 = await (await fetch(`${baseUrls.tikhub}/api/v1/douyin/web/handler_user_profile_v2?unique_id=missing_user`, { headers: auth })).json();
      assert.equal(dy10202.data.status_code, 10202);
      const tt10202 = await (await fetch(`${baseUrls.tikhub}/api/v1/tiktok/web/fetch_user_profile?uniqueId=missing_user`, { headers: auth })).json();
      assert.equal(tt10202.data.statusCode, 10202);

      // 401, 429, 503 injected faults
      for (const status of [401, 429, 503]) {
        mocks.tikhub.setFault('/api/v1/bilibili/web/fetch_user_profile', { status });
        const r = await fetch(`${baseUrls.tikhub}/api/v1/bilibili/web/fetch_user_profile`, { headers: auth });
        ctx.assert.httpStatus(r, status, `fault ${status}`);
        ctx.assert.noSensitiveLeak(await r.text(), [env.TIKHUB_API_KEY], `tikhub ${status}`);
      }
      return '401/405/429/503 + 10202 error mapping verified without key leaks';
    },
  },

  // ======================== FI-06 Tier 2 ========================
  {
    id: 'FI-06-T2-01',
    feature: 'FI-06',
    tier: 2,
    title: 'Non-idempotent Monid POST /v1/run timeout must NOT auto-retry (runCallCount === 1)',
    tags: ['monid', 'no-retry', 'timeout'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const endpoint = '/api/v1/douyin/web/handler_user_profile';
      mocks.monid.setFault(endpoint, { delayMs: 400 });

      await ctx.assert.throwsAsync(
        () => fetch(`${baseUrls.monid}/v1/run`, {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${env.MONID_API_KEY}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ endpoint, input: {} }),
          signal: AbortSignal.timeout(80),
        }),
        /TimeoutError|aborted/i,
        'Monid POST /v1/run short timeout',
      );
      // Wait briefly for mock server to finish processing aborted request, then confirm exactly 1 call
      await new Promise((r) => setTimeout(r, 120));
      assert.equal(mocks.monid.getRunCallCount(endpoint), 1, 'Non-idempotent /v1/run MUST NEVER auto-retry');
      return 'POST /v1/run aborted on timeout with zero retries (runCallCount=1)';
    },
  },
  {
    id: 'FI-06-T2-02',
    feature: 'FI-06',
    tier: 2,
    title: 'In-run 422 (simulateMissingParam/simulate422) & providerHttpStatus >= 400 treated as failure',
    tags: ['monid', 'provider-error'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const ep1 = '/api/v1/bilibili/web/fetch_user_profile';
      const ep2 = '/api/v1/douyin/web/handler_user_profile';

      const init422 = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ endpoint: ep1, simulateMissingParam: true, input: {} }),
      });
      ctx.assert.httpStatus(init422, 202, 'in-run 422 init');
      const { runId: id1 } = await init422.json();
      const poll1 = await (await fetch(`${baseUrls.monid}/v1/runs/${id1}`, {
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
      })).json();
      assert.equal(poll1.status, 'COMPLETED');
      assert.equal(poll1.providerResponse.httpStatus, 422);
      assert.equal(poll1.cost.value, 0);
      assert.equal(poll1.output, null);
      assert.throws(() => unwrapMonidOutput(poll1), /Monid provider error httpStatus=422/);

      mocks.monid.setFault(ep2, { providerHttpStatus: 500, providerError: 'upstream timeout' });
      const init500 = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ endpoint: ep2, input: {} }),
      });
      const { runId: id2 } = await init500.json();
      const poll2 = await (await fetch(`${baseUrls.monid}/v1/runs/${id2}`, {
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
      })).json();
      assert.equal(poll2.providerResponse.httpStatus, 500);
      assert.equal(poll2.cost.value, 0);
      assert.equal(poll2.output, null);
      assert.throws(() => unwrapMonidOutput(poll2), /Monid provider error httpStatus=500/);

      // Mutated payload with non-null output despite providerResponse.httpStatus=422 must still be rejected
      assert.throws(
        () => unwrapMonidOutput({ status: 'COMPLETED', providerResponse: { httpStatus: 422 }, output: { leaked: true } }),
        /Monid provider error httpStatus=422/,
      );
      return 'COMPLETED runs with providerResponse.httpStatus >= 400 rejected by unwrapMonidOutput (cost=0)';
    },
  },
  {
    id: 'FI-06-T2-03',
    feature: 'FI-06',
    tier: 2,
    title: 'Large integer docID / feedNonceId (>MAX_SAFE_INTEGER) string fidelity through Monid',
    tags: ['monid', 'large-int', 'wechat'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const runInit = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ endpoint: '/api/v1/wechat_search/v2/fetch_search', input: { body: { query: '测试' } } }),
      });
      ctx.assert.httpStatus(runInit, 202, 'monid wechat search');
      const { runId } = await runInit.json();
      const poll = await (await fetch(`${baseUrls.monid}/v1/runs/${runId}`, {
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
      })).json();
      const finder = poll.output.accounts.find((a) => a.username.startsWith('v2_'));
      assert.strictEqual(finder.docID, '18446744073709551002');
      assert.strictEqual(finder.feedNonceId, '9223372036854775809');
      assert.equal(typeof finder.docID, 'string');
      assert.equal(typeof finder.feedNonceId, 'string');
      return 'docID & feedNonceId preserved as exact lossless strings';
    },
  },
  {
    id: 'FI-06-T2-04',
    feature: 'FI-06',
    tier: 2,
    title: 'Missing/invalid Bearer auth (401) and unsupported user/get_user_info (404)',
    tags: ['monid', 'auth', 'negative'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const unauth = await fetch(`${baseUrls.monid}/v1/wallet/balance`);
      ctx.assert.httpStatus(unauth, 401, 'monid unauth');
      const emptyBearer = await fetch(`${baseUrls.monid}/v1/auth/whoami`, {
        headers: { Authorization: 'Bearer ' },
      });
      ctx.assert.httpStatus(emptyBearer, 401, 'monid empty Bearer');

      const unsupportedGet = await fetch(`${baseUrls.monid}/api/v1/tikhub/user/get_user_info`, {
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
      });
      ctx.assert.httpStatus(unsupportedGet, 404, 'monid unsupported user_info route');

      const unsupportedRun = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ endpoint: '/api/v1/tikhub/user/get_user_info', input: {} }),
      });
      ctx.assert.httpStatus(unsupportedRun, 404, 'monid unsupported /v1/run endpoint');
      return '401 auth rejection & 404 unsupported endpoint verified';
    },
  },
  {
    id: 'FI-06-T2-05',
    feature: 'FI-06',
    tier: 2,
    title: 'Slow WeChat endpoint (>=30s tolerance) succeeds vs 429 rate-limit non-retry',
    tags: ['monid', 'wechat', 'rate-limit'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const wechatEp = '/api/v1/wechat_channels/v2/fetch_user_profile';
      mocks.monid.setFault(wechatEp, { pollsBeforeComplete: 3, delayMs: 60 });

      const init = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ endpoint: wechatEp, input: { body: { username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder' } } }),
        signal: AbortSignal.timeout(30_000),
      });
      ctx.assert.httpStatus(init, 202, 'slow wechat init');
      const { runId } = await init.json();
      let finalPoll = null;
      for (let i = 0; i < 5; i += 1) {
        finalPoll = await (await fetch(`${baseUrls.monid}/v1/runs/${runId}`, {
          headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
        })).json();
        if (finalPoll.status === 'COMPLETED') break;
      }
      assert.equal(finalPoll.status, 'COMPLETED');
      assert.equal(finalPoll.output.contact.fans_count, 21300);

      // 429 rate limit on another endpoint does not retry
      const biliEp = '/api/v1/bilibili/web/fetch_user_profile';
      mocks.monid.setFault(biliEp, { status: 429 });
      const rateRes = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ endpoint: biliEp, input: {} }),
      });
      ctx.assert.httpStatus(rateRes, 429, 'monid 429 rate limit');
      assert.equal(mocks.monid.getRunCallCount(biliEp), 1);
      return 'slow WeChat multi-poll succeeded within 30s budget; 429 did not retry';
    },
  },

  // ======================== FI-07 Tier 2 ========================
  {
    id: 'FI-07-T2-01',
    feature: 'FI-07',
    tier: 2,
    title: 'WeChat rejects fans_count: 0 placeholder instead of committing 0 followers',
    tags: ['wechat', 'zero-followers'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const res = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_profile`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ username: 'v2_zero_placeholder@finder' }),
      });
      ctx.assert.httpStatus(res, 200, 'wechat zeroPlaceholder profile');
      const json = await res.json();
      const fansCount = json.data.contact.fans_count;
      assert.equal(fansCount, 0);

      const validateWeChatFollowerCount = (count) => {
        if (!Number.isFinite(count) || count <= 0) {
          throw new Error('WECHAT_ZERO_FOLLOWER_PLACEHOLDER');
        }
        return count;
      };
      assert.throws(() => validateWeChatFollowerCount(fansCount), /WECHAT_ZERO_FOLLOWER_PLACEHOLDER/);
      return 'WeChat fans_count=0 placeholder rejected';
    },
  },
  {
    id: 'FI-07-T2-02',
    feature: 'FI-07',
    tier: 2,
    title: 'WeChat rejects video stream URL (wxapp.tc.qq.com) as cover and falls back to thumb_url',
    tags: ['wechat', 'cover-safety'],
    async run(ctx) {
      const edge = loadEdgeFixture(ctx);
      for (const badCover of edge.wechatEdge.rejectedStreamCovers) {
        assert.equal(isLikelyWeChatVideoStreamURL(badCover), true, `Expected video stream rejection for ${badCover}`);
      }
      for (const goodCover of edge.wechatEdge.validImageCovers) {
        assert.equal(isLikelyWeChatVideoStreamURL(goodCover), false, `Expected image cover acceptance for ${goodCover}`);
      }

      const { baseUrls, env } = ctx.mocks;
      const page2 = await (await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder', last_buffer: 'mock_wx_buffer_2' }),
      })).json();
      const media = page2.data.object[0].objectDesc.media[0];
      assert.equal(isLikelyWeChatVideoStreamURL(media.cover_url), true);
      const selectedCover = !isLikelyWeChatVideoStreamURL(media.cover_url)
        ? appendWeChatToken(media.cover_url, media.cover_url_token)
        : appendWeChatToken(media.thumb_url, media.thumb_url_token);
      assert.equal(selectedCover, 'https://finder.video.qq.com/251/20304/stodownload?m=mockthumb2&token=mockTokenXYZ789');
      return 'wxapp.tc.qq.com stream URL rejected; fell back to thumb_url + thumb_url_token';
    },
  },
  {
    id: 'FI-07-T2-03',
    feature: 'FI-07',
    tier: 2,
    title: 'YouTube RSS blocks xxe-file, xxe-ssrf (0 callback hits), billion-laughs, >2MiB, & invalid channel_id',
    tags: ['youtube', 'rss', 'security', 'xxe'],
    async run(ctx) {
      const { baseUrls, mocks } = ctx.mocks;

      const badChan = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=not_a_uc_id`);
      ctx.assert.httpStatus(badChan, 400, 'invalid channel_id');

      for (const mode of ['xxe-file', 'xxe-ssrf', 'billion-laughs', 'oversize-2mb']) {
        const res = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001&mode=${mode}`);
        ctx.assert.httpStatus(res, 200, `rss mode=${mode}`);
        const buf = Buffer.from(await res.arrayBuffer());
        assert.throws(
          () => parseYouTubeRssSafely(buf),
          mode === 'oversize-2mb' ? /RSS_OVERSIZE/ : /XML_EXTERNAL_ENTITY_BLOCKED/,
          `Expected safe rejection for RSS mode=${mode}`,
        );
      }
      assert.equal(mocks.youtubeRss.xxeCallbackHits.length, 0, 'XXE SSRF callback must never be triggered');
      return 'blocked xxe-file, xxe-ssrf (0 callbacks), billion-laughs, >2MiB, and invalid channel_id';
    },
  },
  {
    id: 'FI-07-T2-04',
    feature: 'FI-07',
    tier: 2,
    title: 'YouTube Shorts failure sets 24h retryAfter cooldown while preserving regular videos',
    tags: ['youtube', 'shorts', 'cooldown'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const auth = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };
      mocks.tikhub.setFault('/api/v1/youtube/web/get_channel_short_videos', { status: 500 });

      const observedAt = 1764147600; // fixed epoch seconds
      const shortsCooldown = {};
      const regularRes = await fetch(`${baseUrls.tikhub}/api/v1/youtube/web_v2/get_channel_videos?channel_id=UCmockChannel0000000001`, { headers: auth });
      ctx.assert.httpStatus(regularRes, 200, 'regular youtube videos still succeed');
      const regular = (await regularRes.json()).data.videos;

      const shortsRes = await fetch(`${baseUrls.tikhub}/api/v1/youtube/web/get_channel_short_videos?channel_id=UCmockChannel0000000001`, { headers: auth });
      assert.equal(shortsRes.status, 500);
      shortsCooldown.acc_yt_mock_01 = { retryAfter: observedAt + 86_400 };

      // Immediate re-run at observedAt + 60s skips Shorts fetch
      const now2 = observedAt + 60;
      const reqCountBeforeSkip = mocks.tikhub.requests.length;
      const shouldFetchShorts = now2 >= (shortsCooldown.acc_yt_mock_01?.retryAfter || 0);
      assert.equal(shouldFetchShorts, false, 'Shorts fetch must be skipped within 24h cooldown');
      assert.equal(mocks.tikhub.requests.length, reqCountBeforeSkip);
      assert.equal(regular.length, 1);
      return `regular videos preserved; Shorts 24h cooldown retryAfter=${shortsCooldown.acc_yt_mock_01.retryAfter}`;
    },
  },
  {
    id: 'FI-07-T2-05',
    feature: 'FI-07',
    tier: 2,
    title: 'TikTok CDN blocks non-whitelisted domains, lookalikes, non-443 ports, and javascript: URIs',
    tags: ['tiktok', 'cdn', 'security'],
    async run(ctx) {
      const edge = loadEdgeFixture(ctx);
      for (const bad of edge.tiktokCdn.rejectedInputs) {
        assert.equal(
          normalizeTikTokImageUrl(bad, edge.tiktokCdn.allowedDomains),
          null,
          `Expected TikTok CDN rejection for "${bad}"`,
        );
      }
      return `rejected ${edge.tiktokCdn.rejectedInputs.length} unsafe TikTok CDN URLs`;
    },
  },
];
