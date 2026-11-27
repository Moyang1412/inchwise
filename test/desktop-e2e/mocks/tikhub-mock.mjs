import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PAYLOADS_PATH = path.resolve(__dirname, '..', 'fixtures', 'platform-payloads.json');

export const TIKHUB_ROUTE_METHODS = {
  '/api/v1/bilibili/app/fetch_search_by_type': 'GET',
  '/api/v1/bilibili/web/fetch_user_relation_stat': 'GET',
  '/api/v1/bilibili/web/fetch_user_profile': 'GET',
  '/api/v1/bilibili/web/fetch_user_post_videos': 'GET',
  '/api/v1/bilibili/web/fetch_one_video_v3': 'GET',
  '/api/v1/xiaohongshu/app_v2/search_users': 'GET',
  '/api/v1/xiaohongshu/app_v2/get_user_info': 'GET',
  '/api/v1/xiaohongshu/app_v2/get_user_posted_notes': 'GET',
  '/api/v1/xiaohongshu/app_v2/get_image_note_detail': 'GET',
  '/api/v1/douyin/search/fetch_user_search_v2': 'POST',
  '/api/v1/douyin/search/fetch_user_search': 'POST',
  '/api/v1/douyin/web/handler_user_profile': 'GET',
  '/api/v1/douyin/web/handler_user_profile_v2': 'GET',
  '/api/v1/douyin/web/get_sec_user_id': 'GET',
  '/api/v1/douyin/web/fetch_user_post_videos': 'GET',
  '/api/v1/douyin/web/fetch_one_video_by_share_url': 'GET',
  '/api/v1/wechat_search/v2/fetch_search': 'POST',
  '/api/v1/wechat_channels/v2/fetch_user_profile': 'POST',
  '/api/v1/wechat_channels/v2/fetch_user_videos': 'POST',
  '/api/v1/wechat_channels/v2/fetch_channel_id_to_username': 'POST',
  '/api/v1/wechat_channels/v2/fetch_video_detail': 'POST',
  '/api/v1/youtube/web_v2/search_channels': 'GET',
  '/api/v1/youtube/web_v2/get_channel_description': 'GET',
  '/api/v1/youtube/web_v2/get_channel_videos': 'GET',
  '/api/v1/youtube/web/get_channel_short_videos': 'GET',
  '/api/v1/youtube/web_v2/get_channel_id': 'GET',
  '/api/v1/youtube/web_v2/get_video_info_v2': 'GET',
  '/api/v1/tiktok/app/v3/fetch_user_search_result': 'GET',
  '/api/v1/tiktok/web/fetch_user_profile': 'GET',
  '/api/v1/tiktok/app/v3/fetch_user_post_videos': 'GET',
  '/api/v1/tiktok/app/v3/fetch_one_video_by_share_url': 'GET',
  '/api/v1/tikhub/user/get_user_info': 'GET',
};

function readJsonBody(req) {
  return new Promise((resolve) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const text = Buffer.concat(chunks).toString('utf8').trim();
      if (!text) return resolve({});
      try {
        resolve(JSON.parse(text));
      } catch {
        resolve({ _raw: text });
      }
    });
  });
}

export function resolveTikHubRoutePayload(payloads, pathname, queryParams = {}, body = {}, fault = null) {
  if (pathname === '/api/v1/tikhub/user/get_user_info') {
    return payloads.userInfo;
  }
  const entry = payloads.routes[pathname];
  if (!entry) return null;

  switch (pathname) {
    case '/api/v1/bilibili/web/fetch_user_post_videos':
      return String(queryParams.pn || '1') === '2' ? entry.page2 : entry.page1;
    case '/api/v1/xiaohongshu/app_v2/get_user_posted_notes':
      return queryParams.cursor === 'xhs_cursor_2' ? entry.page2 : entry.page1;
    case '/api/v1/douyin/web/fetch_user_post_videos':
      return String(queryParams.max_cursor || '0') === '1763900000000' ? entry.page2 : entry.page1;
    case '/api/v1/douyin/web/handler_user_profile_v2':
      return queryParams.unique_id === 'missing_user' ? entry.notFound : entry.found;
    case '/api/v1/wechat_channels/v2/fetch_user_profile':
      return (fault?.zeroFollowers || String(body.username || '').includes('zero'))
        ? entry.zeroPlaceholder
        : entry.valid;
    case '/api/v1/wechat_channels/v2/fetch_user_videos':
      return body.last_buffer === 'mock_wx_buffer_2' ? entry.page2 : entry.page1;
    case '/api/v1/youtube/web_v2/get_channel_videos':
      return queryParams.continuation_token === 'yt_cont_page2' ? entry.page2 : entry.page1;
    case '/api/v1/youtube/web/get_channel_short_videos':
      return queryParams.continuation_token === 'yt_shorts_page2' ? entry.page2 : entry.page1;
    case '/api/v1/tiktok/web/fetch_user_profile':
      return queryParams.uniqueId === 'missing_user' ? entry.notFound10202 : entry.found;
    case '/api/v1/tiktok/app/v3/fetch_user_post_videos':
      return String(queryParams.max_cursor || '0') === '1763900000000' ? entry.page2 : entry.page1;
    default:
      return entry;
  }
}

export async function startTikHubMock() {
  const payloads = JSON.parse(fs.readFileSync(PAYLOADS_PATH, 'utf8'));
  const faults = new Map();
  const requests = [];

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    const pathname = url.pathname;
    const queryParams = Object.fromEntries(url.searchParams.entries());
    const body = req.method === 'POST' ? await readJsonBody(req) : {};

    requests.push({
      method: req.method,
      pathname,
      queryParams,
      body,
      auth: req.headers.authorization || null,
    });

    const fault = faults.get(pathname) || faults.get('*') || null;
    if (fault?.delayMs) {
      await new Promise((r) => setTimeout(r, fault.delayMs));
    }
    if (fault?.status) {
      res.writeHead(fault.status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(fault.body || { code: fault.status, message: 'Injected fault' }));
      return;
    }

    const expectedMethod = TIKHUB_ROUTE_METHODS[pathname];
    if (!expectedMethod) {
      res.writeHead(404, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ code: 404, message: `Unknown route: ${pathname}` }));
      return;
    }
    if (req.method !== expectedMethod) {
      res.writeHead(405, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ code: 405, message: `Expected ${expectedMethod} for ${pathname}` }));
      return;
    }

    const auth = req.headers.authorization || '';
    if (!auth.startsWith('Bearer ') || auth.length <= 7) {
      res.writeHead(401, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ code: 401, message: 'Missing Bearer token' }));
      return;
    }

    const payload = resolveTikHubRoutePayload(payloads, pathname, queryParams, body, fault);
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(payload));
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    name: 'tikhub',
    port,
    baseUrl,
    routeCount: Object.keys(TIKHUB_ROUTE_METHODS).length,
    requests,
    setFault(routeOrGlobal, config) {
      faults.set(routeOrGlobal, config);
    },
    clearFaults() {
      faults.clear();
    },
    reset() {
      faults.clear();
      requests.length = 0;
    },
    close() {
      return new Promise((resolve) => server.close(resolve));
    },
  };
}
