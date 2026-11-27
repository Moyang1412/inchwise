import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { TIKHUB_ROUTE_METHODS } from '../../mocks/tikhub-mock.mjs';

function loadEdgeFixture(ctx) {
  return JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'domain-a-gateway-edge.json'), 'utf8'));
}

export function unwrapMonidOutput(runResult) {
  if (!runResult || runResult.status !== 'COMPLETED') {
    throw new Error(`Monid run not completed: ${runResult?.status}`);
  }
  const httpStatus = runResult.providerResponse?.httpStatus ?? 500;
  if (httpStatus >= 400 || runResult.output == null) {
    throw new Error(`Monid provider error httpStatus=${httpStatus}`);
  }
  const out = runResult.output;
  if (out && typeof out === 'object' && Object.prototype.hasOwnProperty.call(out, 'code') && Object.prototype.hasOwnProperty.call(out, 'data')) {
    return out.data;
  }
  return out;
}

async function runMonidAsync(baseUrl, apiKey, endpoint, input = {}) {
  const initRes = await fetch(`${baseUrl}/v1/run`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${apiKey}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ endpoint, input }),
  });
  if (initRes.status !== 202) {
    const body = await initRes.json().catch(() => ({}));
    const err = new Error(`Monid POST /v1/run failed with HTTP ${initRes.status}`);
    err.status = initRes.status;
    err.body = body;
    throw err;
  }
  const { runId } = await initRes.json();
  let polls = 0;
  while (polls < 10) {
    polls += 1;
    const pollRes = await fetch(`${baseUrl}/v1/runs/${runId}`, {
      headers: { Authorization: `Bearer ${apiKey}` },
    });
    const pollJson = await pollRes.json();
    if (pollJson.status !== 'RUNNING') {
      return { runId, polls, result: pollJson };
    }
  }
  throw new Error(`Monid run ${runId} exceeded max polls`);
}

export function appendWeChatToken(rawUrl, token) {
  if (!rawUrl || !token) return rawUrl;
  const cleanToken = String(token).replace(/^[?&]+/, '').replace(/^token=/, '');
  if (!cleanToken) return rawUrl;
  let parsed;
  try {
    parsed = new URL(rawUrl);
  } catch {
    const sep = rawUrl.includes('?') ? '&' : '?';
    return `${rawUrl}${sep}token=${cleanToken}`;
  }
  if (parsed.searchParams.get('token') === cleanToken) {
    return rawUrl;
  }
  const sep = rawUrl.includes('?') ? '&' : '?';
  return `${rawUrl}${sep}token=${cleanToken}`;
}

function parseWorkCount(raw) {
  if (typeof raw === 'number' && Number.isFinite(raw)) return Math.trunc(raw);
  const text = String(raw || '').trim().toLowerCase().replace(/,/g, '');
  const m = text.match(/^(\d+(?:\.\d+)?)\s*(k|w|m|万)?/);
  if (!m) return 0;
  const base = Number(m[1]);
  const unit = m[2] || '';
  const mult = unit === 'k' ? 1000 : unit === 'w' || unit === '万' ? 10000 : unit === 'm' ? 1000000 : 1;
  return Math.round(base * mult);
}

function parseAtomEntries(xml) {
  if (/<!DOCTYPE|<!ENTITY/i.test(xml)) {
    throw new Error('XML DOCTYPE/ENTITY rejected');
  }
  const entries = [];
  const entryMatches = xml.matchAll(/<entry>([\s\S]*?)<\/entry>/g);
  for (const m of entryMatches) {
    const block = m[1];
    const videoId = block.match(/<yt:videoId>([^<]+)<\/yt:videoId>/)?.[1] || '';
    const href = block.match(/<link[^>]*href="([^"]+)"/)?.[1] || '';
    const publishedAt = block.match(/<published>([^<]+)<\/published>/)?.[1] || '';
    const title = block.match(/<title>([^<]+)<\/title>/)?.[1] || '';
    const views = Number(block.match(/<media:statistics[^>]*views="(\d+)"/)?.[1] || 0);
    const likes = Number(block.match(/<media:starRating[^>]*count="(\d+)"/)?.[1] || 0);
    entries.push({ videoId, href, publishedAt, title, views, likes });
  }
  return entries;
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
  const ok = allowedDomains.some((d) => host === d || host.endsWith(`.${d}`));
  return ok ? parsed.toString() : null;
}

export const cases = [
  // ======================== FI-05 Tier 1 ========================
  {
    id: 'FI-05-T1-01',
    feature: 'FI-05',
    tier: 1,
    title: 'All 31 business routes + get_user_info exact method parity & 401 auth guard',
    tags: ['tikhub', 'routes'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const routes = Object.entries(TIKHUB_ROUTE_METHODS);
      assert.equal(routes.length, 32, 'Expected 31 business routes + 1 get_user_info');

      for (const [pathname, method] of routes) {
        const res = await fetch(`${baseUrls.tikhub}${pathname}`, {
          method,
          headers: {
            Authorization: `Bearer ${env.TIKHUB_API_KEY}`,
            ...(method === 'POST' ? { 'Content-Type': 'application/json' } : {}),
          },
          ...(method === 'POST' ? { body: JSON.stringify({}) } : {}),
        });
        ctx.assert.httpStatus(res, 200, `tikhub ${method} ${pathname}`);
        const json = await res.json();
        assert.equal(json.code, 200, `Expected code=200 on ${pathname}`);
      }

      const unauth = await fetch(`${baseUrls.tikhub}/api/v1/tikhub/user/get_user_info`);
      ctx.assert.httpStatus(unauth, 401, 'tikhub missing Bearer auth');
      return `verified all ${routes.length} TikHub routes (GET/POST) + 401 unauth`;
    },
  },
  {
    id: 'FI-05-T1-02',
    feature: 'FI-05',
    tier: 1,
    title: '6-platform 2-page cursor pagination produces distinct page1/page2 works',
    tags: ['tikhub', 'pagination', '6-platforms'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const auth = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };

      // 1. Bilibili
      const bili1 = await (await fetch(`${baseUrls.tikhub}/api/v1/bilibili/web/fetch_user_post_videos?host_mid=10000001&pn=1`, { headers: auth })).json();
      const bili2 = await (await fetch(`${baseUrls.tikhub}/api/v1/bilibili/web/fetch_user_post_videos?host_mid=10000001&pn=2`, { headers: auth })).json();
      assert.notEqual(bili1.data.list.vlist[0].bvid, bili2.data.list.vlist[0].bvid);

      // 2. Xiaohongshu
      const xhs1 = await (await fetch(`${baseUrls.tikhub}/api/v1/xiaohongshu/app_v2/get_user_posted_notes?user_id=640000000000000001000001`, { headers: auth })).json();
      assert.equal(xhs1.data.has_more, true);
      const xhsCursor = xhs1.data.notes[0].cursor;
      const xhs2 = await (await fetch(`${baseUrls.tikhub}/api/v1/xiaohongshu/app_v2/get_user_posted_notes?user_id=640000000000000001000001&cursor=${xhsCursor}`, { headers: auth })).json();
      assert.equal(xhs2.data.has_more, false);
      assert.notEqual(xhs1.data.notes[0].note_id, xhs2.data.notes[0].note_id);

      // 3. Douyin
      const dy1 = await (await fetch(`${baseUrls.tikhub}/api/v1/douyin/web/fetch_user_post_videos?sec_user_id=mock`, { headers: auth })).json();
      assert.equal(dy1.data.has_more, true);
      const dy2 = await (await fetch(`${baseUrls.tikhub}/api/v1/douyin/web/fetch_user_post_videos?sec_user_id=mock&max_cursor=${dy1.data.max_cursor}`, { headers: auth })).json();
      assert.equal(dy2.data.has_more, false);
      assert.notEqual(dy1.data.aweme_list[0].aweme_id, dy2.data.aweme_list[0].aweme_id);

      // 4. WeChat Channels
      const wx1 = await (await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({ username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder' }),
      })).json();
      assert.equal(wx1.data.up_continue, 1);
      const wx2 = await (await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({ username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder', last_buffer: wx1.data.last_buffer }),
      })).json();
      assert.equal(wx2.data.up_continue, 0);
      assert.notEqual(wx1.data.object[0].id, wx2.data.object[0].id);

      // 5. YouTube (long + shorts)
      const yt1 = await (await fetch(`${baseUrls.tikhub}/api/v1/youtube/web_v2/get_channel_videos?channel_id=UCmockChannel0000000001`, { headers: auth })).json();
      const yt2 = await (await fetch(`${baseUrls.tikhub}/api/v1/youtube/web_v2/get_channel_videos?channel_id=UCmockChannel0000000001&continuation_token=${yt1.data.continuation_token}`, { headers: auth })).json();
      assert.equal(yt2.data.continuation_token, null);
      assert.notEqual(yt1.data.videos[0].video_id, yt2.data.videos[0].video_id);

      // 6. TikTok
      const tt1 = await (await fetch(`${baseUrls.tikhub}/api/v1/tiktok/app/v3/fetch_user_post_videos?sec_uid=mock`, { headers: auth })).json();
      const tt2 = await (await fetch(`${baseUrls.tikhub}/api/v1/tiktok/app/v3/fetch_user_post_videos?sec_uid=mock&max_cursor=${tt1.data.max_cursor}`, { headers: auth })).json();
      assert.equal(tt2.data.has_more, false);
      assert.notEqual(tt1.data.aweme_list[0].aweme_id, tt2.data.aweme_list[0].aweme_id);

      return '6-platform 2-page cursor pagination verified';
    },
  },
  {
    id: 'FI-05-T1-03',
    feature: 'FI-05',
    tier: 1,
    title: 'TikHub get_user_info diagnostics & YYYY-MM.json monthly quota reserve (<5000)',
    tags: ['tikhub', 'quota'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const res = await fetch(`${baseUrls.tikhub}/api/v1/tikhub/user/get_user_info`, {
        headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}` },
      });
      ctx.assert.httpStatus(res, 200, 'get_user_info');
      const info = await res.json();
      assert.equal(info.user_data.balance, 25.4);
      assert.equal(info.user_data.free_credit, 1.0);
      assert.equal(info.user_data.account_disabled, false);

      const quotaDir = path.join(ctx.sandbox.makeRootDir('fi05-quota'), 'quota');
      fs.mkdirSync(quotaDir, { recursive: true, mode: 0o700 });
      const ledgerPath = path.join(quotaDir, '2026-11.json');
      const initial = { month: '2026-11', used: 10, limit: 5000 };
      fs.writeFileSync(ledgerPath, JSON.stringify(initial), { mode: 0o600 });

      const current = JSON.parse(fs.readFileSync(ledgerPath, 'utf8'));
      assert.ok(current.used < current.limit);
      current.used += 1;
      fs.writeFileSync(ledgerPath, JSON.stringify(current), { mode: 0o600 });
      assert.equal(JSON.parse(fs.readFileSync(ledgerPath, 'utf8')).used, 11);
      return `balance=${info.user_data.balance} quota=11/5000`;
    },
  },
  {
    id: 'FI-05-T1-04',
    feature: 'FI-05',
    tier: 1,
    title: 'Share-link and homepage reverse lookup routes across 6 platforms',
    tags: ['tikhub', 'share-link'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const auth = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };

      const checks = [
        { method: 'GET', url: `${baseUrls.tikhub}/api/v1/bilibili/web/fetch_one_video_v3?bvid=BV1mock000001`, check: (j) => j.data.data.View.bvid === 'BV1mock000001' },
        { method: 'GET', url: `${baseUrls.tikhub}/api/v1/xiaohongshu/app_v2/get_image_note_detail?note_id=670000000000000001000001`, check: (j) => j.data.note_list[0].id === '670000000000000001000001' },
        { method: 'GET', url: `${baseUrls.tikhub}/api/v1/douyin/web/fetch_one_video_by_share_url?share_url=https://v.douyin.com/mock`, check: (j) => j.data.aweme_detail.aweme_id === '7440000000000000001' },
        { method: 'GET', url: `${baseUrls.tikhub}/api/v1/douyin/web/get_sec_user_id?url=https://www.douyin.com/user/mock`, check: (j) => j.data === 'MS4wLjABAAAAmockDouyinSecUid0001' },
        { method: 'POST', url: `${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_video_detail`, check: (j) => j.data.id === '1489000000000000001' },
        { method: 'GET', url: `${baseUrls.tikhub}/api/v1/youtube/web_v2/get_video_info_v2?video_id=TKOg6RiC96g`, check: (j) => j.data.channel_id === 'UCmockChannel0000000001' },
        { method: 'GET', url: `${baseUrls.tikhub}/api/v1/tiktok/app/v3/fetch_one_video_by_share_url?share_url=https://vm.tiktok.com/mock`, check: (j) => j.data.aweme_detail.aweme_id === '7550000000000000001' },
      ];
      for (const c of checks) {
        const res = await fetch(c.url, {
          method: c.method,
          headers: { ...auth, ...(c.method === 'POST' ? { 'Content-Type': 'application/json' } : {}) },
          ...(c.method === 'POST' ? { body: JSON.stringify({ id: '1489000000000000001' }) } : {}),
        });
        ctx.assert.httpStatus(res, 200, c.url);
        const json = await res.json();
        assert.equal(c.check(json), true, `Unexpected payload on ${c.url}`);
      }
      return `verified ${checks.length} share-link & reverse-lookup routes`;
    },
  },
  {
    id: 'FI-05-T1-05',
    feature: 'FI-05',
    tier: 1,
    title: 'Douyin dynamic_patch.raw_data embedded JSON extraction & v2 search',
    tags: ['tikhub', 'douyin'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const headers = {
        Authorization: `Bearer ${env.TIKHUB_API_KEY}`,
        'Content-Type': 'application/json',
      };
      const resV1 = await fetch(`${baseUrls.tikhub}/api/v1/douyin/search/fetch_user_search`, {
        method: 'POST',
        headers,
        body: JSON.stringify({ keyword: '测试' }),
      });
      ctx.assert.httpStatus(resV1, 200, 'douyin fetch_user_search');
      const v1 = await resV1.json();
      const rawJson = JSON.parse(v1.data.data[0].dynamic_patch.raw_data);
      assert.equal(rawJson.user_list[0].user_info.sec_uid, 'MS4wLjABAAAAmockDouyinSecUid0001');
      assert.equal(rawJson.user_list[0].user_info.unique_id, 'douyin_mock_01');

      const resV2 = await fetch(`${baseUrls.tikhub}/api/v1/douyin/search/fetch_user_search_v2`, {
        method: 'POST',
        headers,
        body: JSON.stringify({ keyword: '测试' }),
      });
      ctx.assert.httpStatus(resV2, 200, 'douyin fetch_user_search_v2');
      const v2 = await resV2.json();
      assert.equal(v2.data.user_list[0].user_info.follower_count, 45200);
      return 'Douyin dynamic_patch.raw_data JSON + v2 search parsed';
    },
  },

  // ======================== FI-06 Tier 1 ========================
  {
    id: 'FI-06-T1-01',
    feature: 'FI-06',
    tier: 1,
    title: 'Monid connectivity whoami and wallet/balance real-time USD check',
    tags: ['monid', 'wallet'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const auth = { Authorization: `Bearer ${env.MONID_API_KEY}` };

      const whoRes = await fetch(`${baseUrls.monid}/v1/auth/whoami`, { headers: auth });
      ctx.assert.httpStatus(whoRes, 200, 'monid whoami');
      const who = await whoRes.json();
      assert.equal(who.authenticated, true);
      assert.equal(who.accountId, 'acct_mock_0001');

      const balRes = await fetch(`${baseUrls.monid}/v1/wallet/balance`, { headers: auth });
      ctx.assert.httpStatus(balRes, 200, 'monid wallet/balance');
      const bal = await balRes.json();
      assert.equal(bal.balanceUsd, 18.75);
      assert.equal(bal.currency, 'USD');
      return `whoami=${who.accountId} balance=$${bal.balanceUsd}`;
    },
  },
  {
    id: 'FI-06-T1-02',
    feature: 'FI-06',
    tier: 1,
    title: 'POST /v1/discover & POST /v1/inspect method enforcement (GET -> 404)',
    tags: ['monid', 'discover', 'inspect'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const headers = {
        Authorization: `Bearer ${env.MONID_API_KEY}`,
        'Content-Type': 'application/json',
      };

      const getDisc = await fetch(`${baseUrls.monid}/v1/discover`, { headers });
      ctx.assert.httpStatus(getDisc, 404, 'GET /v1/discover must 404');
      const getInsp = await fetch(`${baseUrls.monid}/v1/inspect`, { headers });
      ctx.assert.httpStatus(getInsp, 404, 'GET /v1/inspect must 404');

      const postDisc = await fetch(`${baseUrls.monid}/v1/discover`, {
        method: 'POST',
        headers,
        body: JSON.stringify({}),
      });
      ctx.assert.httpStatus(postDisc, 200, 'POST /v1/discover');
      const disc = await postDisc.json();
      assert.equal(disc.endpoints.length, 31);
      assert.equal(disc.endpoints.includes('/api/v1/tikhub/user/get_user_info'), false);

      const postInsp = await fetch(`${baseUrls.monid}/v1/inspect`, {
        method: 'POST',
        headers,
        body: JSON.stringify({ endpoint: '/api/v1/douyin/web/handler_user_profile' }),
      });
      ctx.assert.httpStatus(postInsp, 200, 'POST /v1/inspect valid');
      const insp = await postInsp.json();
      assert.equal(insp.method, 'GET');

      const badInsp = await fetch(`${baseUrls.monid}/v1/inspect`, {
        method: 'POST',
        headers,
        body: JSON.stringify({ endpoint: '/api/v1/tikhub/user/get_user_info' }),
      });
      ctx.assert.httpStatus(badInsp, 404, 'POST /v1/inspect unsupported');
      return 'POST /v1/discover (31 routes) & /v1/inspect verified vs GET 404';
    },
  },
  {
    id: 'FI-06-T1-03',
    feature: 'FI-06',
    tier: 1,
    title: 'POST /v1/run HTTP 202 + GET /v1/runs/{runId} multi-poll & output unwrap',
    tags: ['monid', 'async-run'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const endpoint = '/api/v1/bilibili/web/fetch_user_profile';
      mocks.monid.setFault(endpoint, { pollsBeforeComplete: 2 });

      const { polls, result } = await runMonidAsync(baseUrls.monid, env.MONID_API_KEY, endpoint, {
        queryParams: { host_mid: '10000001' },
      });
      assert.equal(polls, 2, 'Expected 1 RUNNING poll + 1 COMPLETED poll');
      assert.equal(result.status, 'COMPLETED');
      assert.equal(result.providerResponse.httpStatus, 200);
      assert.equal(result.cost.value, 0.002);
      const unwrapped = unwrapMonidOutput(result);
      assert.equal(unwrapped.mid, 10000001);
      assert.equal(unwrapped.name, '测试创作者B站');
      return `multi-poll completed in ${polls} polls (mid=${unwrapped.mid})`;
    },
  },
  {
    id: 'FI-06-T1-04',
    feature: 'FI-06',
    tier: 1,
    title: 'Wrapped {"code":200,"data":...} vs direct unwrapped output compatibility',
    tags: ['monid', 'unwrap'],
    async run(ctx) {
      const edge = loadEdgeFixture(ctx);
      const unwrappedData = unwrapMonidOutput({
        status: 'COMPLETED',
        providerResponse: { httpStatus: 200 },
        output: edge.monidWrappedVsUnwrapped.unwrapped,
      });
      const wrappedData = unwrapMonidOutput({
        status: 'COMPLETED',
        providerResponse: { httpStatus: 200 },
        output: edge.monidWrappedVsUnwrapped.wrapped,
      });
      assert.deepEqual(unwrappedData, wrappedData);

      const live = await runMonidAsync(
        ctx.mocks.baseUrls.monid,
        ctx.mocks.env.MONID_API_KEY,
        edge.monidWrappedVsUnwrapped.endpoint,
        { queryParams: { sec_user_id: 'mock' } },
      );
      const liveData = unwrapMonidOutput(live.result);
      assert.equal(liveData.user.sec_uid, unwrappedData.user.sec_uid);
      return 'wrapped and unwrapped Monid output normalized identically';
    },
  },
  {
    id: 'FI-06-T1-05',
    feature: 'FI-06',
    tier: 1,
    title: 'POST /v1/runs/{runId}/stop cancellation & 402 automatic fallback to TikHub',
    tags: ['monid', 'stop', 'fallback'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const endpoint = '/api/v1/bilibili/web/fetch_user_profile';
      mocks.monid.setFault(endpoint, { pollsBeforeComplete: 5 });

      const initRes = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.MONID_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ endpoint, input: { queryParams: { host_mid: '10000001' } } }),
      });
      ctx.assert.httpStatus(initRes, 202, 'monid init before stop');
      const { runId } = await initRes.json();

      const stopRes = await fetch(`${baseUrls.monid}/v1/runs/${runId}/stop`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
      });
      ctx.assert.httpStatus(stopRes, 200, 'monid stop');
      assert.equal((await stopRes.json()).status, 'STOPPED');

      const pollAfterStop = await fetch(`${baseUrls.monid}/v1/runs/${runId}`, {
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
      });
      const stoppedBody = await pollAfterStop.json();
      assert.equal(stoppedBody.status, 'STOPPED');
      assert.equal(stoppedBody.output, null);

      // Now inject 402 on Monid -> DataGateway falls back to TikHub
      mocks.monid.setFault(endpoint, { status: 402, body: { error: { code: 'INSUFFICIENT_BALANCE' } } });
      let sourceUsed = 'monid';
      let profileData;
      try {
        const res = await runMonidAsync(baseUrls.monid, env.MONID_API_KEY, endpoint, {});
        profileData = unwrapMonidOutput(res.result);
      } catch (err) {
        if (err.status === 402) {
          sourceUsed = 'tikhub';
          const fallbackRes = await fetch(`${baseUrls.tikhub}${endpoint}?host_mid=10000001`, {
            headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}` },
          });
          ctx.assert.httpStatus(fallbackRes, 200, 'tikhub 402 fallback');
          profileData = (await fallbackRes.json()).data;
        } else {
          throw err;
        }
      }
      assert.equal(sourceUsed, 'tikhub');
      assert.equal(profileData.mid, 10000001);
      return 'run stop + 402 Monid->TikHub fallback verified';
    },
  },

  // ======================== FI-07 Tier 1 ========================
  {
    id: 'FI-07-T1-01',
    feature: 'FI-07',
    tier: 1,
    title: 'WeChat candidate filter accepts v2_...@finder and drops gh_... official accounts',
    tags: ['wechat', 'filter'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const res = await fetch(`${baseUrls.tikhub}/api/v1/wechat_search/v2/fetch_search`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.TIKHUB_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ query: '测试' }),
      });
      ctx.assert.httpStatus(res, 200, 'wechat fetch_search');
      const json = await res.json();
      const filtered = (json.data.accounts || []).filter((acc) => {
        const u = String(acc.username || '');
        return u.startsWith('v2_') && u.endsWith('@finder') && u.length > 10 && !u.startsWith('gh_');
      });
      assert.equal(filtered.length, 1);
      assert.equal(filtered[0].username, 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder');
      return 'gh_ official account excluded; v2_...@finder kept';
    },
  },
  {
    id: 'FI-07-T1-02',
    feature: 'FI-07',
    tier: 1,
    title: 'WeChat cover_url_token / thumb_url_token concatenation without duplication',
    tags: ['wechat', 'cover-token'],
    async run(ctx) {
      const edge = loadEdgeFixture(ctx);
      for (const variant of edge.wechatEdge.tokenVariants) {
        assert.equal(appendWeChatToken(variant.base, variant.token), variant.expected);
      }

      const { baseUrls, env } = ctx.mocks;
      const res = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.TIKHUB_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder' }),
      });
      const json = await res.json();
      const media = json.data.object[0].objectDesc.media[0];
      const once = appendWeChatToken(media.cover_url, media.cover_url_token);
      const twice = appendWeChatToken(once, media.cover_url_token);
      assert.equal(once, 'https://finder.video.qq.com/251/20304/stodownload?m=mockcover1&token=mockTokenABC123');
      assert.equal(twice, once, 'Re-appending token must be idempotent');

      // Explicit collision guard: token string inside another query param (?m=mockTokenABC123) must still append &token= once
      const collidingUrl = 'https://finder.video.qq.com/251/20304/stodownload?m=mockTokenABC123';
      const appendedCollision = appendWeChatToken(collidingUrl, 'mockTokenABC123');
      assert.equal(
        appendedCollision,
        'https://finder.video.qq.com/251/20304/stodownload?m=mockTokenABC123&token=mockTokenABC123',
        'Token occurring in non-token query param must not suppress &token= append',
      );
      assert.equal(new URL(appendedCollision).searchParams.get('token'), 'mockTokenABC123');
      assert.equal(
        appendWeChatToken(appendedCollision, 'mockTokenABC123'),
        appendedCollision,
        'Second call after collision-safe append must not duplicate token',
      );
      return 'WeChat cover_url_token idempotent & query-param-safe concatenation verified';
    },
  },
  {
    id: 'FI-07-T1-03',
    feature: 'FI-07',
    tier: 1,
    title: 'YouTube number_of_views + Atom RSS 15 items & /shorts/<id> merge',
    tags: ['youtube', 'rss', 'shorts'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const auth = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };

      const shortsJson = await (await fetch(`${baseUrls.tikhub}/api/v1/youtube/web/get_channel_short_videos?channel_id=UCmockChannel0000000001`, { headers: auth })).json();
      const firstShort = shortsJson.data.videos[0];
      assert.equal(parseWorkCount(firstShort.number_of_views), 48_000);

      const rssRes = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001`);
      ctx.assert.httpStatus(rssRes, 200, 'youtube rss');
      const rssEntries = parseAtomEntries(await rssRes.text());
      assert.equal(rssEntries.length, 15);
      const shortsInRss = rssEntries.filter((e) => e.href.includes('/shorts/'));
      assert.equal(shortsInRss.length, 5);

      const byId = new Map();
      for (const e of rssEntries) {
        byId.set(e.videoId, { ...e });
      }
      const existing = byId.get(firstShort.video_id);
      assert.ok(existing, 'Short ShtMock0001 should exist in RSS feed');
      const merged = {
        ...existing,
        views: Math.max(existing.views, parseWorkCount(firstShort.number_of_views)),
        url: existing.href,
      };
      assert.equal(merged.views, 48_000);
      assert.equal(merged.url, 'https://www.youtube.com/shorts/ShtMock0001');
      assert.match(merged.publishedAt, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\+00:00$/);
      return `merged 15 RSS entries (5 /shorts/) + number_of_views=${merged.views}`;
    },
  },
  {
    id: 'FI-07-T1-04',
    feature: 'FI-07',
    tier: 1,
    title: 'TikTok 16 CDN domains whitelist acceptance & http:// / // HTTPS upgrade',
    tags: ['tiktok', 'cdn', 'https'],
    async run(ctx) {
      const edge = loadEdgeFixture(ctx);
      const domains = edge.tiktokCdn.allowedDomains;
      assert.equal(domains.length, 16, 'Must test all 16 TikTok CDN domains');

      for (const domain of domains) {
        const httpUrl = `http://p16-sign.${domain}/cover.jpg`;
        const protoRel = `//p16-sign.${domain}/cover.jpg`;
        assert.equal(normalizeTikTokImageUrl(httpUrl, domains), `https://p16-sign.${domain}/cover.jpg`);
        assert.equal(normalizeTikTokImageUrl(protoRel, domains), `https://p16-sign.${domain}/cover.jpg`);
      }
      for (const inp of edge.tiktokCdn.upgradeInputs) {
        const normalized = normalizeTikTokImageUrl(inp, domains);
        assert.ok(normalized && normalized.startsWith('https://'));
      }
      return 'all 16 TikTok CDN domains accepted & upgraded to HTTPS';
    },
  },
  {
    id: 'FI-07-T1-05',
    feature: 'FI-07',
    tier: 1,
    title: 'WeChat fetch_channel_id_to_username & fetch_video_detail cover extraction',
    tags: ['wechat', 'detail'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const headers = {
        Authorization: `Bearer ${env.TIKHUB_API_KEY}`,
        'Content-Type': 'application/json',
      };

      const lookupRes = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_channel_id_to_username`, {
        method: 'POST',
        headers,
        body: JSON.stringify({ channel_id: '100001' }),
      });
      ctx.assert.httpStatus(lookupRes, 200, 'wechat fetch_channel_id_to_username');
      const lookup = await lookupRes.json();
      assert.match(lookup.data.username, /^v2_.*@finder$/);

      const detailRes = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_video_detail`, {
        method: 'POST',
        headers,
        body: JSON.stringify({ id: '1489000000000000001' }),
      });
      ctx.assert.httpStatus(detailRes, 200, 'wechat fetch_video_detail');
      const detail = await detailRes.json();
      const media = detail.data.objectDesc.media[0];
      const cover = appendWeChatToken(media.cover_url, media.cover_url_token);
      assert.equal(cover, 'https://finder.video.qq.com/251/20304/stodownload?m=mockcover1&token=mockTokenABC123');
      return 'WeChat channel_id->username + fetch_video_detail cover extraction verified';
    },
  },
];
