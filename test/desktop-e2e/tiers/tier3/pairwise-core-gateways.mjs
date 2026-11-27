import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildAppSeedFromDomainBWorkspace } from '../../lib/app-mock-bridge.mjs';
import { loadDomainBFixtures, openDomainBPage } from '../../lib/domain-b-visual-ext.mjs';
import { atomicWriteState, recoverStateFromWorkspace } from '../tier1/domain-a-fi01-03-state.mjs';
import { appendWeChatToken, unwrapMonidOutput } from '../tier1/domain-a-fi05-07-gateways.mjs';
import { decideDailyRefresh } from '../tier1/domain-a-fi08-10-media-cred-ai.mjs';
import { ensureWorkbenchAppMode } from '../tier1/domain-c-fi14-workbench.mjs';
import { scanPersonalPaths, validateEnvExample } from '../tier1/domain-c-fi17-oss-release.mjs';
import { isPrivateOrLinkLocalHost } from '../tier2/domain-c-fi14-workbench.mjs';
import { scanDesktopSourceForLeaks } from '../tier2/domain-c-fi17-oss-release.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../../../..');
const TEST_DESKTOP_E2E_DIR = path.join(REPO_ROOT, 'test', 'desktop-e2e');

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

function cloneJson(obj) {
  return JSON.parse(JSON.stringify(obj));
}

function loadJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function maskSecret(token) {
  if (!token || token.length < 10) return '***';
  return `${token.slice(0, 4)}...${token.slice(-4)}`;
}

function resolveCredentialSlot({ envKeys, fileKey, kcKey, envObj, fileObj, keychainObj, isolatedRoot }) {
  for (const k of envKeys) {
    if (envObj[k]) return { source: `env:${k}`, value: envObj[k] };
  }
  if (fileObj[fileKey]) return { source: 'localFile', value: fileObj[fileKey] };
  if (!isolatedRoot && keychainObj[kcKey]) return { source: 'keychain', value: keychainObj[kcKey] };
  return { source: 'none', value: null };
}

function isAllowedImageCdn(host) {
  const h = String(host || '').toLowerCase();
  return ALLOWED_IMAGE_CDN_DOMAINS.some((d) => h === d || h.endsWith(`.${d}`));
}

function normalizeTikTokCdnUrl(raw, allowedDomains) {
  if (!raw || typeof raw !== 'string') return null;
  let candidate = raw.trim();
  if (candidate.startsWith('//')) candidate = `https:${candidate}`;
  if (candidate.startsWith('http://')) candidate = `https://${candidate.slice(7)}`;
  let u;
  try {
    u = new URL(candidate);
  } catch {
    return null;
  }
  if (u.protocol !== 'https:' || u.username || u.password || u.port) return null;
  const host = u.hostname.toLowerCase();
  return allowedDomains.some((d) => host === d || host.endsWith(`.${d}`)) ? u.toString() : null;
}

async function runMonidAsyncOnce(baseUrl, apiKey, endpoint, input = {}) {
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
    const err = new Error(`Monid POST /v1/run HTTP ${initRes.status}`);
    err.status = initRes.status;
    err.body = body;
    throw err;
  }
  const { runId } = await initRes.json();
  for (let i = 0; i < 8; i += 1) {
    const pollRes = await fetch(`${baseUrl}/v1/runs/${runId}`, {
      headers: { Authorization: `Bearer ${apiKey}` },
    });
    const pollJson = await pollRes.json();
    if (pollJson.status !== 'RUNNING') {
      return pollJson;
    }
  }
  throw new Error(`Monid run ${runId} timed out`);
}

async function safeDownloadWithSsrfGuard(urlStr, { maxRedirects = 5, allowedMockOrigin = null } = {}) {
  let current = urlStr;
  for (let hop = 0; hop <= maxRedirects; hop += 1) {
    const parsed = new URL(current);
    if (!['http:', 'https:'].includes(parsed.protocol) || parsed.username || parsed.password) {
      throw new Error('SSRF_BLOCKED_SCHEME_OR_CRED');
    }
    const isInitialMock = hop === 0 && allowedMockOrigin && parsed.origin === allowedMockOrigin;
    if (!isInitialMock && isPrivateOrLinkLocalHost(parsed.hostname)) {
      throw new Error(`SSRF_BLOCKED_HOST:${parsed.hostname}`);
    }
    const res = await fetch(current, { redirect: 'manual' });
    if (res.status >= 300 && res.status < 400) {
      const loc = res.headers.get('location');
      if (!loc) throw new Error('REDIRECT_MISSING_LOCATION');
      const nextUrl = new URL(loc, current);
      if (isPrivateOrLinkLocalHost(nextUrl.hostname)) {
        throw new Error(`SSRF_BLOCKED_REDIRECT:${nextUrl.hostname}`);
      }
      current = nextUrl.toString();
      continue;
    }
    return res;
  }
  throw new Error('TOO_MANY_REDIRECTS');
}

export const cases = [
  // Pair 2: FI-10 x FI-06 (primary FI-10)
  {
    id: 'FI-10-T3-01',
    feature: 'FI-10',
    tier: 3,
    title: 'FI-10 x FI-06: CredentialStore env override -> Monid whoami & wallet/balance live query + key redaction',
    tags: ['tier3', 'pairwise', 'FI-10', 'FI-06'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('t3-fi10-fi06');
      const credPath = path.join(rootDir, 'credentials.json');
      const staleFileKey = ['monid', 'mock', 'stale_file_0000'].join('_');
      const keychainKey = ['monid', 'mock', 'keychain_0000'].join('_');

      fs.writeFileSync(credPath, JSON.stringify({ monidApiKey: staleFileKey }), { mode: 0o600 });
      const fileObj = loadJson(credPath);

      const childEnv = ctx.sandbox.sanitizedChildEnv({
        MONID_API_KEY: ctx.mocks.env.MONID_API_KEY,
        INCHWISE_ROOT: rootDir,
      });

      const resolved = resolveCredentialSlot({
        envKeys: ['MONID_API_KEY'],
        fileKey: 'monidApiKey',
        kcKey: 'monidApiKey',
        envObj: childEnv,
        fileObj,
        keychainObj: { monidApiKey: keychainKey },
        isolatedRoot: true,
      });
      assert.equal(resolved.source, 'env:MONID_API_KEY');
      assert.equal(resolved.value, ctx.mocks.env.MONID_API_KEY);

      // Keychain must stay blocked when isolatedRoot=true and env is absent
      const fallbackFile = resolveCredentialSlot({
        envKeys: ['MONID_API_KEY'],
        fileKey: 'monidApiKey',
        kcKey: 'monidApiKey',
        envObj: {},
        fileObj: {},
        keychainObj: { monidApiKey: keychainKey },
        isolatedRoot: true,
      });
      assert.equal(fallbackFile.source, 'none');

      // Query Monid whoami & wallet/balance using env-resolved key
      const auth = { Authorization: `Bearer ${resolved.value}` };
      const whoRes = await fetch(`${ctx.mocks.baseUrls.monid}/v1/auth/whoami`, { headers: auth });
      ctx.assert.httpStatus(whoRes, 200, 'monid whoami with env override');
      const who = await whoRes.json();
      assert.equal(who.authenticated, true);

      const balRes = await fetch(`${ctx.mocks.baseUrls.monid}/v1/wallet/balance`, { headers: auth });
      ctx.assert.httpStatus(balRes, 200, 'monid balance with env override');
      const bal = await balRes.json();
      assert.equal(bal.balanceUsd, 18.75);
      assert.equal(bal.currency, 'USD');

      // Masked IPC status & redacted error log must never contain plaintext keys
      const ipcStatus = {
        source: resolved.source,
        monidPreview: maskSecret(resolved.value),
        balanceUsd: bal.balanceUsd,
      };
      ctx.assert.noSensitiveLeak(ipcStatus, [resolved.value, staleFileKey, keychainKey], 'fi10-fi06-ipc');

      if (ctx.mode === 'app') {
        await ctx.appDriver.verifyBinaryLaunchContract();
        if (ctx.appDriver.appBin) {
          const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
          atomicWriteState(rootDir, base, { canonical: ctx.canonical });
          const cliRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, ['--root', rootDir, '--export', 'accounts'], {
            cwd: rootDir,
            env: childEnv,
            timeoutMs: 15000,
          });
          assert.equal(cliRes.status, 0, cliRes.stderr);
          assert.equal(JSON.parse(cliRes.stdout).ok, true);
        }
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          monidConfigured: true,
        });
        seed.monidKey = resolved.value;
        await openDomainBPage(ctx, {
          route: '/#/settings',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          await page.click('[data-testid="settings-tab-connections"]');
          await page.click('[data-testid="refresh-monid-balance-btn"]');
          await page.waitForFunction(
            () => document.querySelector('[data-testid="monid-balance-info"]')?.textContent?.includes('$18.75'),
            null,
            { timeout: 5000 },
          );
          const boxText = await page.textContent('[data-testid="monid-settings-box"]');
          assert.ok(boxText.includes('...') && boxText.includes('0001'), `Expected masked Monid preview, got: ${boxText}`);
          ctx.assert.noSensitiveLeak(boxText, [resolved.value], 'settings-monid-box-leak');
        });
      }
      return `env override=${resolved.source}, balance=$${bal.balanceUsd}, masked=${ipcStatus.monidPreview}`;
    },
  },

  // Pair 3: FI-06 x FI-05 (primary FI-06)
  {
    id: 'FI-06-T3-01',
    feature: 'FI-06',
    tier: 3,
    title: 'FI-06 x FI-05: Monid 402 & async provider 500 -> single-shot no-retry fallback to TikHub + quota ledger',
    tags: ['tier3', 'pairwise', 'FI-06', 'FI-05'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const rootDir = ctx.sandbox.makeRootDir('t3-fi06-fi05');
      const quotaDir = path.join(rootDir, 'quota');
      fs.mkdirSync(quotaDir, { recursive: true, mode: 0o700 });
      const quotaPath = path.join(quotaDir, '2026-11.json');
      fs.writeFileSync(quotaPath, JSON.stringify({ month: '2026-11', used: 20, limit: 5000 }), { mode: 0o600 });

      const biliEndpoint = '/api/v1/bilibili/web/fetch_user_profile';
      const dyEndpoint = '/api/v1/douyin/web/handler_user_profile';
      mocks.monid.setFault(biliEndpoint, { status: 402, body: { error: { code: 'INSUFFICIENT_BALANCE' } } });
      mocks.monid.setFault(dyEndpoint, { providerHttpStatus: 500, providerError: 'upstream timeout' });

      const fetchWithFallback = async (endpoint, query) => {
        try {
          const runRes = await runMonidAsyncOnce(baseUrls.monid, env.MONID_API_KEY, endpoint, { queryParams: query });
          return { gateway: 'monid', data: unwrapMonidOutput(runRes) };
        } catch {
          const qs = new URLSearchParams(query).toString();
          const thRes = await fetch(`${baseUrls.tikhub}${endpoint}?${qs}`, {
            headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}` },
          });
          ctx.assert.httpStatus(thRes, 200, `tikhub fallback ${endpoint}`);
          const ledger = loadJson(quotaPath);
          assert.ok(ledger.used < ledger.limit);
          ledger.used += 1;
          fs.writeFileSync(quotaPath, JSON.stringify(ledger), { mode: 0o600 });
          const thJson = await thRes.json();
          return { gateway: 'tikhub', data: thJson.data };
        }
      };

      const biliOut = await fetchWithFallback(biliEndpoint, { host_mid: '10000001' });
      const dyOut = await fetchWithFallback(dyEndpoint, { sec_user_id: 'MS4wLjABAAAAmockDouyinSecUid0001' });

      assert.equal(biliOut.gateway, 'tikhub');
      assert.equal(biliOut.data.mid, 10000001);
      assert.equal(dyOut.gateway, 'tikhub');
      assert.equal(dyOut.data.user.follower_count, 45200);

      // Non-idempotent POST /v1/run must NEVER be retried automatically
      assert.equal(mocks.monid.getRunCallCount(biliEndpoint), 1);
      assert.equal(mocks.monid.getRunCallCount(dyEndpoint), 1);

      const finalLedger = loadJson(quotaPath);
      assert.equal(finalLedger.used, 22);

      if (ctx.mode === 'app') {
        mocks.monid.reset();
        mocks.tikhub.reset();
        const biliRelEndpoint = '/api/v1/bilibili/web/fetch_user_relation_stat';
        mocks.monid.setFault(biliRelEndpoint, { status: 402, body: { error: { code: 'INSUFFICIENT_BALANCE' } } });
        mocks.monid.setFault(dyEndpoint, { providerHttpStatus: 500, providerError: 'upstream timeout' });
        try {
          const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
          const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
            withAccounts: true,
            monidConfigured: true,
            tikhubConfigured: true,
            dataSource: 'auto',
            extraAccounts: [
              {
                id: 'acc_dy_fallback_01',
                brand: '示例品牌A',
                platform: '抖音',
                displayName: '测试抖音兜底',
                url: 'https://www.douyin.com/user/MS4wLjABAAAAmockDouyinSecUid0001',
                enabled: true,
                notes: '',
                avatarUrl: null,
              },
            ],
          });
          seed.platformBindings.acc_dy_fallback_01 = {
            id: 'MS4wLjABAAAAmockDouyinSecUid0001',
            platform: '抖音',
          };
          await openDomainBPage(ctx, {
            route: '/#/accounts',
            colorScheme: 'light',
            useMockBridge: true,
            seed,
          }, async (page) => {
            await page.click('[data-testid="brand-platform-row-acc_bili_mock_01"]');
            await page.click('[data-testid="account-refresh-btn"]');
            await page.waitForFunction(
              () => (document.querySelector('[data-testid="account-detail-header"]')?.textContent || '').includes('12,450')
                || (document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '').includes('12,450'),
              null,
              { timeout: 8000 },
            );
            assert.equal(mocks.monid.getRunCallCount(biliRelEndpoint), 1);

            await page.click('[data-testid="brand-platform-row-acc_dy_fallback_01"]');
            await page.click('[data-testid="account-refresh-btn"]');
            await page.waitForFunction(
              () => {
                const txt = document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '';
                return txt.includes('45,200') || txt.includes('45200');
              },
              null,
              { timeout: 8000 },
            );
            assert.equal(mocks.monid.getRunCallCount(dyEndpoint), 1);
            const usage = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_tikhub_monthly_usage'));
            assert.equal(usage.used, 2, `Expected 2 TikHub fallback calls (2 profile routes), got ${usage.used}`);
          });
        } finally {
          mocks.monid.clearFaults();
        }
      }

      return `Monid 402/500 fell back to TikHub with 1 run call each; quota=${finalLedger.used}/5000`;
    },
  },

  // Pair 4: FI-05 x FI-07 (primary FI-05)
  {
    id: 'FI-05-T3-01',
    feature: 'FI-05',
    tier: 3,
    title: 'FI-05 x FI-07: TikHub multi-platform refresh -> WeChat v2_@finder filter, cover_url_token, YT views & TikTok CDN',
    tags: ['tier3', 'pairwise', 'FI-05', 'FI-07'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      const edge = loadJson(path.join(ctx.fixturesDir, 'domain-a-gateway-edge.json'));
      const auth = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };
      const postHeaders = { ...auth, 'Content-Type': 'application/json' };

      // 1. WeChat search candidate filter (accept v2_...@finder, reject gh_...)
      const wxSearch = await (await fetch(`${baseUrls.tikhub}/api/v1/wechat_search/v2/fetch_search`, {
        method: 'POST',
        headers: postHeaders,
        body: JSON.stringify({ query: '测试' }),
      })).json();
      const validAccounts = wxSearch.data.accounts.filter((a) => {
        const u = String(a.username || '');
        return u.startsWith('v2_') && u.endsWith('@finder') && !u.startsWith('gh_') && a.fans_count > 0;
      });
      assert.equal(validAccounts.length, 1);
      assert.equal(validAccounts[0].docID, '18446744073709551002');

      // Reject 0-follower placeholder profile
      const zeroProf = await (await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_profile`, {
        method: 'POST',
        headers: postHeaders,
        body: JSON.stringify({ username: 'v2_zero_placeholder@finder' }),
      })).json();
      assert.equal(zeroProf.data.contact.fans_count, 0);

      // 2. WeChat videos pagination + cover_url_token + reject 20302 stream URL
      const wxV1 = await (await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: postHeaders,
        body: JSON.stringify({ username: validAccounts[0].username }),
      })).json();
      const m1 = wxV1.data.object[0].objectDesc.media[0];
      const cover1 = appendWeChatToken(m1.cover_url, m1.cover_url_token);
      assert.equal(cover1, 'https://finder.video.qq.com/251/20304/stodownload?m=mockcover1&token=mockTokenABC123');
      assert.equal(appendWeChatToken(cover1, m1.cover_url_token), cover1);

      const wxV2 = await (await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: postHeaders,
        body: JSON.stringify({ username: validAccounts[0].username, last_buffer: wxV1.data.last_buffer }),
      })).json();
      const m2 = wxV2.data.object[0].objectDesc.media[0];
      assert.ok(/\/20302\//.test(m2.cover_url), 'page2 cover_url is stream URL that must be rejected');
      const fallbackThumb2 = appendWeChatToken(m2.thumb_url, m2.thumb_url_token);
      assert.equal(fallbackThumb2, 'https://finder.video.qq.com/251/20304/stodownload?m=mockthumb2&token=mockTokenXYZ789');

      // 3. YouTube Shorts number_of_views & TikTok CDN whitelist normalization
      const ytShorts = await (await fetch(`${baseUrls.tikhub}/api/v1/youtube/web/get_channel_short_videos?channel_id=UCmockChannel0000000001`, {
        headers: auth,
      })).json();
      assert.equal(ytShorts.data.videos[0].number_of_views, '48K views');

      const ttVideos = await (await fetch(`${baseUrls.tikhub}/api/v1/tiktok/app/v3/fetch_user_post_videos?sec_uid=MS4wLjABAAAAmockTikTokSecUid0001`, {
        headers: auth,
      })).json();
      const rawTtCover = ttVideos.data.aweme_list[0].video.cover_original_scale.url_list[0];
      const normalizedTt = normalizeTikTokCdnUrl(rawTtCover.replace('https://', 'http://'), edge.tiktokCdn.allowedDomains);
      assert.equal(normalizedTt, rawTtCover);

      if (ctx.mode === 'app') {
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          monidConfigured: false,
          tikhubConfigured: true,
          dataSource: 'tikHub',
          extraAccounts: [
            {
              id: 'acc_wx_pair_01',
              brand: '示例品牌A',
              platform: '视频号',
              displayName: '测试视频号兼容',
              url: '',
              enabled: true,
              notes: '',
              avatarUrl: null,
            },
            {
              id: 'acc_wx_zero_01',
              brand: '示例品牌A',
              platform: '视频号',
              displayName: '测试视频号零粉占位',
              url: '',
              enabled: true,
              notes: '',
              avatarUrl: null,
            },
          ],
        });
        seed.platformBindings.acc_wx_pair_01 = { id: validAccounts[0].username, platform: '视频号' };
        seed.platformBindings.acc_wx_zero_01 = { id: 'v2_zero_placeholder@finder', platform: '视频号' };

        await openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          const wxCands = await page.evaluate(
            () => window.__INCHWISE_MOCK_BRIDGE__.invoke('search_gateway_users', { platform: '视频号', keyword: '测试' }),
          );
          assert.equal(wxCands.every((c) => c.id.startsWith('v2_') && c.id.endsWith('@finder')), true);
          assert.equal(wxCands.some((c) => c.id.startsWith('gh_')), false);

          await page.click('[data-testid="brand-platform-row-acc_wx_pair_01"]');
          await page.click('[data-testid="account-refresh-btn"]');
          await page.waitForFunction(
            () => {
              const txt = document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '';
              return txt.includes('21,300') || txt.includes('21300');
            },
            null,
            { timeout: 8000 },
          );
          const snapAfterWx = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          const wxWorks = snapAfterWx.followerWorks.acc_wx_pair_01 || [];
          assert.ok(wxWorks.length >= 1 && wxWorks[0].coverUrl?.includes('token=mockTokenABC123'));

          const zeroRes = await page.evaluate(
            () => window.__INCHWISE_MOCK_BRIDGE__.invoke('refresh_account_data', { accountId: 'acc_wx_zero_01' }),
          );
          assert.equal(zeroRes.followers, null);
          assert.ok(String(zeroRes.warning || '').includes('0 粉'), `Expected 0-follower guard warning, got: ${zeroRes.warning}`);
        });
      }

      return `WeChat v2_@finder + token/anti-20302 + YT Shorts (${ytShorts.data.videos[0].number_of_views}) + TikTok CDN verified`;
    },
  },

  // Pair 5: FI-07 x FI-08 (primary FI-07)
  {
    id: 'FI-07-T3-01',
    feature: 'FI-07',
    tier: 3,
    title: 'FI-07 x FI-08: WeChat/TikTok CDN whitelist -> RemoteImageCache 403 Referer retry, 0600 perms & cache hit dedup',
    tags: ['tier3', 'pairwise', 'FI-07', 'FI-08'],
    async run(ctx) {
      const { baseUrls, mocks } = ctx.mocks;
      const edge = loadJson(path.join(ctx.fixturesDir, 'domain-a-gateway-edge.json'));
      const cacheDir = path.join(ctx.sandbox.makeRootDir('t3-fi07-fi08'), 'image-cache');
      fs.mkdirSync(cacheDir, { recursive: true, mode: 0o700 });

      // Validate CDN whitelist rules before caching
      assert.equal(isAllowedImageCdn('finder.video.qq.com'), true);
      assert.equal(isAllowedImageCdn('p16-pu-sign-no.tiktokcdn-eu.com'), true);
      assert.equal(isAllowedImageCdn('evil-tiktokcdn.com'), false);
      for (const bad of edge.tiktokCdn.rejectedInputs) {
        assert.equal(normalizeTikTokCdnUrl(bad, edge.tiktokCdn.allowedDomains), null, `Must reject ${bad}`);
      }

      const fetchAndCache = async (urlStr, cdnHost, platform) => {
        if (!isAllowedImageCdn(cdnHost)) throw new Error(`CDN_BLOCKED:${cdnHost}`);
        const key = crypto.createHash('sha256').update(urlStr).digest('hex');
        const imgPath = path.join(cacheDir, `${key}.img`);
        const metaPath = path.join(cacheDir, `${key}.meta.json`);
        if (fs.existsSync(imgPath) && fs.existsSync(metaPath)) {
          return { cacheHit: true, imgPath, metaPath, bytes: fs.readFileSync(imgPath) };
        }
        let res = await fetch(urlStr);
        if (res.status === 403 && REFERER_BY_PLATFORM[platform]) {
          res = await fetch(urlStr, { headers: { Referer: REFERER_BY_PLATFORM[platform] } });
        }
        ctx.assert.httpStatus(res, 200, `cache image ${platform}`);
        const bytes = Buffer.from(await res.arrayBuffer());
        assert.ok(bytes.length <= 2 * 1024 * 1024);
        fs.writeFileSync(imgPath, bytes, { mode: 0o600 });
        fs.writeFileSync(metaPath, JSON.stringify({ sourceUrlSha256: key, platform, size: bytes.length }), { mode: 0o600 });
        return { cacheHit: false, imgPath, metaPath, bytes };
      };

      const wxUrl = `${baseUrls.media}/image/wx_cover.png?requireReferer=wechat&cdn=finder.video.qq.com`;
      const wxRes = await fetchAndCache(wxUrl, 'finder.video.qq.com', 'wechat');
      assert.equal(wxRes.cacheHit, false);
      assert.equal(mocks.media.requests.length, 2); // 403 then 200 with Referer

      const ttUrl = `${baseUrls.media}/image/tt_cover.png?requireReferer=tiktok&cdn=tiktokcdn-eu.com`;
      const ttRes = await fetchAndCache(ttUrl, 'p16-pu-sign-no.tiktokcdn-eu.com', 'tiktok');
      assert.equal(ttRes.cacheHit, false);
      assert.equal(mocks.media.requests.length, 4);

      if (process.platform !== 'win32') {
        assert.equal(fs.statSync(wxRes.imgPath).mode & 0o777, 0o600);
        assert.equal(fs.statSync(ttRes.metaPath).mode & 0o777, 0o600);
      }

      // Cache dedup check -> zero extra HTTP requests
      const wxHit = await fetchAndCache(wxUrl, 'finder.video.qq.com', 'wechat');
      assert.equal(wxHit.cacheHit, true);
      assert.equal(mocks.media.requests.length, 4);

      if (ctx.mode === 'app') {
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'light',
          seed: buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true }),
        }, async (page) => {
          const badErr = await page.evaluate(async () => {
            try {
              await window.__INCHWISE_MOCK_BRIDGE__.invoke('ensure_cached_image', {
                folder: 'workCovers',
                key: 'bad_cdn',
                url: 'https://evil-tiktokcdn.com/bad.png',
              });
              return null;
            } catch (e) {
              return String(e?.message || e);
            }
          });
          assert.match(badErr || '', /allowlist|rejected/i);

          const upgraded = await page.evaluate(() =>
            window.__INCHWISE_MOCK_BRIDGE__.invoke('ensure_cached_image', {
              folder: 'workCovers',
              key: 'tt_http',
              url: 'http://p16-pu-sign-no.tiktokcdn-eu.com/cover.png',
            }),
          );
          assert.equal(upgraded.playbackUrl, 'https://p16-pu-sign-no.tiktokcdn-eu.com/cover.png');

          const reqBefore = mocks.media.requests.length;
          const cachedWx = await page.evaluate(
            (u) => window.__INCHWISE_MOCK_BRIDGE__.invoke('ensure_cached_image', { folder: 'workCovers', key: 'wx_app', url: u }),
            wxUrl,
          );
          assert.equal(cachedWx.relativePath, 'covers/works/wx_app.png');
          assert.equal(mocks.media.requests.length, reqBefore + 2, 'App bridge must perform 403 -> Referer retry');
          assert.equal(mocks.media.requests.at(-1)?.headers?.referer, 'https://channels.weixin.qq.com/');
        });
      }

      return 'WeChat & TikTok covers passed CDN whitelist, 403 Referer retry, 0600 disk cache & dedup';
    },
  },

  // Pair 10: FI-01 x FI-02 (primary FI-01)
  {
    id: 'FI-01-T3-01',
    feature: 'FI-01',
    tier: 3,
    title: 'FI-01 x FI-02: state.json v2 unknown extra passthrough -> CanonicalJSON SHA-256 byte-for-byte & Swift parity',
    tags: ['tier3', 'pairwise', 'FI-01', 'FI-02'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('t3-fi01-fi02');
      const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      const mig = loadJson(path.join(ctx.fixturesDir, 'tier34-scenarios.json')).crossPlatformMigration;
      const edge = loadJson(path.join(ctx.fixturesDir, 'state-edge-unicode.json'));

      base.revision += 1;
      base.extraCompatField = {
        ...base.extraCompatField,
        ...mig.extraCompat,
        utf16Edge: edge.utf16Edge,
        numbersEdge: [0, -0, 1e-7, 1e21, 9007199254740991, 9007199254740992],
      };

      const { targetPath, hash } = atomicWriteState(rootDir, base, { canonical: ctx.canonical });
      const reloaded = loadJson(targetPath);
      ctx.assert.stateV2Envelope(reloaded, 'fi01-fi02-reloaded');
      ctx.assert.canonicalParity(reloaded, hash, 'fi01-fi02-reloaded');
      assert.deepEqual(reloaded.extraCompatField.winLayout.unicodeTags, ['跨端', '🚀', '\uE000']);

      const swift = ctx.canonical.computeSwiftCanonicalHash(targetPath);
      if (swift.available) {
        assert.equal(swift.hash, hash, 'Swift CanonicalJSON.swift hash mismatch with extraCompatField');
      }

      // Mutating coreMeta must NOT change hash, mutating extraCompatField MUST change hash
      const coreMut = cloneJson(reloaded);
      coreMut.coreMeta.revision = 9999;
      assert.equal(ctx.canonical.canonicalStateHash(coreMut), hash);

      const extraMut = cloneJson(reloaded);
      extraMut.extraCompatField.winLayout.themeFlag = 1;
      assert.notEqual(ctx.canonical.canonicalStateHash(extraMut), hash);

      if (ctx.mode === 'app' && ctx.appDriver.appBin) {
        const expRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, ['--root', rootDir, '--export', 'accounts'], {
          cwd: rootDir,
          timeoutMs: 15000,
        });
        assert.equal(expRes.status, 0, expRes.stderr);
        assert.equal(JSON.parse(expRes.stdout).accounts.length, reloaded.accounts.length);

        const addRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
          '--root', rootDir,
          'account', 'snapshot', 'add',
          '--account', reloaded.accounts[0].id,
          '--date', '2026-11-26',
          '--followers', '1.2万',
          '--source', 'browser:chrome',
        ], { cwd: rootDir, timeoutMs: 15000 });
        assert.equal(addRes.status, 0, addRes.stderr || addRes.stdout);

        const rustReloaded = loadJson(targetPath);
        assert.deepEqual(rustReloaded.extraCompatField.winLayout.unicodeTags, ['跨端', '🚀', '\uE000']);
        ctx.assert.canonicalParity(rustReloaded, null, 'rust-fi01-fi02-roundtrip');
        const rustSwift = ctx.canonical.computeSwiftCanonicalHash(targetPath);
        if (rustSwift.available) {
          assert.equal(rustSwift.hash, rustReloaded.coreMeta.stateHash, 'Rust & Swift CanonicalJSON mismatch after write-back');
        }
      }

      return `extra passthrough + CanonicalJSON parity verified (swift=${swift.available ? 'exact' : 'skipped'})`;
    },
  },

  // Pair 11: FI-02 x FI-03 (primary FI-02)
  {
    id: 'FI-02-T3-01',
    feature: 'FI-02',
    tier: 3,
    title: 'FI-02 x FI-03: pending-commit crash recovery & corrupt backup rejection -> CanonicalJSON SHA-256 verification',
    tags: ['tier3', 'pairwise', 'FI-02', 'FI-03'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('t3-fi02-fi03');
      const backupsDir = path.join(rootDir, 'backups');
      fs.mkdirSync(backupsDir, { recursive: true, mode: 0o700 });

      const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      const corruptCases = loadJson(path.join(ctx.fixturesDir, 'state-corrupt-cases.json'));

      // Valid rev 7 backup
      const validRev7 = cloneJson(base);
      validRev7.revision = 7;
      validRev7.coreMeta.revision = 7;
      validRev7.coreMeta.stateHash = ctx.canonical.canonicalStateHash(validRev7);
      fs.writeFileSync(path.join(backupsDir, 'state-rev7.json'), JSON.stringify(validRev7), { mode: 0o600 });

      // Forged rev 8 backup with tampered hash -> CanonicalJSON must reject!
      const forgedRev8 = cloneJson(base);
      forgedRev8.revision = 8;
      forgedRev8.coreMeta.revision = 8;
      forgedRev8.coreMeta.stateHash = 'sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      fs.writeFileSync(path.join(backupsDir, 'state-rev8-forged.json'), JSON.stringify(forgedRev8), { mode: 0o600 });

      // Corrupt primary state.json + pending-commit.json
      fs.writeFileSync(path.join(rootDir, 'state.json'), corruptCases.truncatedJson, { mode: 0o600 });
      fs.writeFileSync(path.join(rootDir, 'pending-commit.json'), JSON.stringify({
        ...corruptCases.pendingCommit,
        afterHash: validRev7.coreMeta.stateHash,
        event: { id: 'evt_rec_01', type: 'state.recovered', stateHash: validRev7.coreMeta.stateHash },
      }), { mode: 0o600 });

      const recovered = recoverStateFromWorkspace(rootDir, { canonical: ctx.canonical, assertApi: ctx.assert });
      assert.equal(recovered.restoredRevision, 7, 'Must reject forged rev 8 and restore verified rev 7');
      assert.ok(recovered.quarantinePath && fs.existsSync(recovered.quarantinePath));

      const restored = loadJson(path.join(rootDir, 'state.json'));
      ctx.assert.stateV2Envelope(restored, 'post-recovery');
      ctx.assert.canonicalParity(restored, validRev7.coreMeta.stateHash, 'post-recovery');

      const swift = ctx.canonical.computeSwiftCanonicalHash(path.join(rootDir, 'state.json'));
      if (swift.available) {
        assert.equal(swift.hash, validRev7.coreMeta.stateHash);
      }

      // Replay pending-commit if hash matches, then remove journal
      const pending = loadJson(path.join(rootDir, 'pending-commit.json'));
      assert.equal(ctx.canonical.canonicalStateHash(restored), pending.afterHash);
      fs.appendFileSync(path.join(rootDir, 'events.ndjson'), `${JSON.stringify(pending.event)}\n`, { mode: 0o600 });
      fs.unlinkSync(path.join(rootDir, 'pending-commit.json'));
      assert.equal(fs.existsSync(path.join(rootDir, 'pending-commit.json')), false);

      if (ctx.mode === 'app' && ctx.appDriver.appBin) {
        const rustRoot = ctx.sandbox.makeRootDir('t3-fi02-fi03-rust');
        const rustBackups = path.join(rustRoot, 'backups');
        fs.mkdirSync(rustBackups, { recursive: true, mode: 0o700 });
        fs.writeFileSync(path.join(rustBackups, 'state-rev7.json'), JSON.stringify(validRev7), { mode: 0o600 });
        fs.writeFileSync(path.join(rustBackups, 'state-rev8-forged.json'), JSON.stringify(forgedRev8), { mode: 0o600 });
        fs.writeFileSync(path.join(rustRoot, 'state.json'), corruptCases.truncatedJson, { mode: 0o600 });
        fs.writeFileSync(path.join(rustRoot, 'pending-commit.json'), JSON.stringify({
          ...corruptCases.pendingCommit,
          previousCommits: [
            { event: { id: 'evt_rust_rec_01', type: 'state.recovered', beforeHash: validRev7.coreMeta.stateHash, revision: 7, afterHash: validRev7.coreMeta.stateHash } },
          ],
        }), { mode: 0o600 });

        const rustRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
          '--root', rustRoot,
          'account', 'snapshot', 'add',
          '--account', validRev7.accounts[0].id,
          '--date', '2026-11-26',
          '--followers', '13000',
          '--source', 'browser:chrome',
        ], { cwd: rustRoot, timeoutMs: 15000 });
        assert.equal(rustRes.status, 0, rustRes.stderr || rustRes.stdout);
        const rustRestored = loadJson(path.join(rustRoot, 'state.json'));
        assert.equal(rustRestored.revision, 8, 'Rust must recover rev 7 (not forged rev 8 -> 9) and increment to 8');
        ctx.assert.canonicalParity(rustRestored, null, 'rust-post-recovery');
        assert.ok(fs.readdirSync(rustRoot).some((f) => f.startsWith('corrupt-')), 'Rust must quarantine corrupt state.json');
        const rustSwift = ctx.canonical.computeSwiftCanonicalHash(path.join(rustRoot, 'state.json'));
        if (rustSwift.available) {
          assert.equal(rustSwift.hash, rustRestored.coreMeta.stateHash);
        }
      }

      return `rejected forged rev8, restored rev7 (${validRev7.coreMeta.stateHash.slice(0, 18)}...) + replayed journal`;
    },
  },

  // Pair 12: FI-04 x FI-03 (primary FI-04)
  {
    id: 'FI-04-T3-01',
    feature: 'FI-04',
    tier: 3,
    title: 'FI-04 x FI-03: --root <mktemp> launch isolation -> sandbox atomic persistence & real state.json SHA-256 untouched',
    tags: ['tier3', 'pairwise', 'FI-04', 'FI-03'],
    async run(ctx) {
      const realBefore = ctx.guards.captureRealStateSet();
      const spec = ctx.appDriver.buildLaunchSpec();
      assert.deepEqual(spec.args, ['--root', ctx.sandboxRoot]);
      assert.equal(spec.env.INCHWISE_ROOT, ctx.sandboxRoot);

      const isolatedRoot = ctx.sandboxRoot;
      const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      const { targetPath, hash } = atomicWriteState(isolatedRoot, base, { canonical: ctx.canonical });
      assert.equal(path.dirname(targetPath), isolatedRoot);
      ctx.assert.canonicalParity(loadJson(targetPath), hash, 'isolated-root-state');

      // Verify state.lock contention inside isolatedRoot
      const lockPath = path.join(isolatedRoot, 'state.lock');
      const fd = fs.openSync(lockPath, 'wx', 0o600);
      fs.writeFileSync(fd, `pid=${process.pid}\n`);
      fs.closeSync(fd);
      assert.throws(() => fs.openSync(lockPath, 'wx', 0o600), /EEXIST/);
      fs.unlinkSync(lockPath);

      if (ctx.mode === 'app') {
        await ctx.appDriver.verifyBinaryLaunchContract();
        if (ctx.appDriver.appBin) {
          const { child } = await ctx.appDriver.launchAppProcess();
          let exitedCode = null;
          let exitedSignal = null;
          let spawnError = null;
          let stderr = '';
          child.stderr?.on('data', (c) => { stderr += c.toString('utf8'); });
          const closePromise = new Promise((resolve) => {
            child.once('close', (code, signal) => {
              exitedCode = code;
              exitedSignal = signal;
              resolve({ code, signal });
            });
            child.once('error', (err) => {
              spawnError = err;
              resolve({ error: err });
            });
          });

          try {
            await Promise.race([
              closePromise,
              new Promise((resolve) => setTimeout(resolve, 800)),
            ]);
            if (spawnError) {
              throw new Error(`--app-bin failed to spawn: ${spawnError.message}`);
            }
            if ((exitedCode !== null && exitedCode !== 0) || exitedSignal !== null) {
              throw new Error(`--app-bin exited prematurely (code=${exitedCode}, signal=${exitedSignal}): ${stderr}`);
            }
          } finally {
            if (!spawnError && exitedCode === null && exitedSignal === null) {
              try { child.kill('SIGTERM'); } catch {}
              await Promise.race([
                closePromise,
                new Promise((resolve) => setTimeout(() => {
                  try { child.kill('SIGKILL'); } catch {}
                  resolve();
                }, 800)),
              ]);
            }
          }
          assert.equal(fs.existsSync(targetPath), true);
          ctx.assert.stateV2Envelope(loadJson(targetPath), 'post-app-bin-isolated-state');
        }
      }

      const realAfter = ctx.guards.captureRealStateSet();
      const cmp = ctx.guards.compareStateFingerprints(realBefore, realAfter);
      assert.equal(cmp.ok, true, `Real user state mutated: ${cmp.diffs.join('; ')}`);
      return `isolated --root=${path.basename(isolatedRoot)} verified; real state SHA-256 unchanged`;
    },
  },

  // Pair 18: FI-08 x FI-04 (primary FI-08)
  {
    id: 'FI-08-T3-01',
    feature: 'FI-08',
    tier: 3,
    title: 'FI-08 x FI-04: --root sandbox launch -> DailyRefreshScheduler auto-disabled while normal mode fires at 09:00',
    tags: ['tier3', 'pairwise', 'FI-08', 'FI-04'],
    async run(ctx) {
      const spec = ctx.appDriver.buildLaunchSpec();
      assert.equal(spec.args[0], '--root');
      assert.equal(spec.env.INCHWISE_ROOT, ctx.sandboxRoot);

      const t0859 = Date.UTC(2026, 10, 26, 8, 59, 0);
      const t0905 = Date.UTC(2026, 10, 26, 9, 5, 0);

      // In --root sandbox mode, scheduler must ALWAYS be disabled regardless of time or enabled flag
      assert.equal(decideDailyRefresh({ isIsolatedRoot: true, usesKeychain: false, enabled: true, nowMs: t0905 }), 'disabled');
      assert.equal(decideDailyRefresh({ isIsolatedRoot: true, usesKeychain: true, enabled: true, nowMs: t0905 }), 'disabled');

      // In normal production mode, 08:59 waits, 09:05 refreshes, retry backs off 3600s
      assert.equal(decideDailyRefresh({ isIsolatedRoot: false, usesKeychain: true, enabled: true, nowMs: t0859 }), 'wait');
      assert.equal(decideDailyRefresh({ isIsolatedRoot: false, usesKeychain: true, enabled: true, nowMs: t0905 }), 'refresh');
      assert.equal(decideDailyRefresh({
        isIsolatedRoot: false,
        usesKeychain: true,
        enabled: true,
        nowMs: t0905 + 1800_000,
        lastFailed: true,
        lastAttemptMs: t0905,
        attemptsToday: 1,
      }), 'wait');
      assert.equal(decideDailyRefresh({
        isIsolatedRoot: false,
        usesKeychain: true,
        enabled: true,
        nowMs: t0905 + 3600_000,
        lastFailed: true,
        lastAttemptMs: t0905,
        attemptsToday: 1,
      }), 'refresh');

      if (ctx.mode === 'app') {
        await ctx.appDriver.verifyBinaryLaunchContract();
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        await openDomainBPage(ctx, {
          route: '/#/settings',
          colorScheme: 'light',
          seed: buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true }),
        }, async (page) => {
          const notice = page.locator('[data-testid="scheduler-isolated-notice"]');
          await notice.waitFor({ state: 'visible', timeout: 5000 });
          assert.match(await notice.innerText(), /独立工作区不会后台自动刷新/);
        });
      }
      return 'DailyRefreshScheduler disabled under --root and 09:00/backoff verified in normal mode';
    },
  },

  // Pair 19: FI-03 x FI-09 (primary FI-03)
  {
    id: 'FI-03-T3-01',
    feature: 'FI-03',
    tier: 3,
    title: 'FI-03 x FI-09: SSRF internal-network trap blocked -> zero state.json pollution & zero temp residue',
    tags: ['tier3', 'pairwise', 'FI-03', 'FI-09'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('t3-fi03-fi09');
      const mediaDir = path.join(rootDir, 'benchmark-media');
      fs.mkdirSync(mediaDir, { recursive: true, mode: 0o700 });

      const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      const { targetPath, hash } = atomicWriteState(rootDir, base, { canonical: ctx.canonical });
      const beforeFp = ctx.guards.captureStateFingerprint(targetPath);

      const { baseUrls, mocks } = ctx.mocks;
      const allowedMockOrigin = new URL(baseUrls.media).origin;

      for (const trap of [
        `${baseUrls.media}/redirect?target=ssrf-loopback`,
        `${baseUrls.media}/redirect?target=ssrf-metadata`,
        'http://127.0.0.1/ssrf',
        'https://169.254.169.254/latest/meta-data/',
        'http://[::ffff:127.0.0.1]/video.mp4',
      ]) {
        await ctx.assert.throwsAsync(
          () => safeDownloadWithSsrfGuard(trap, { allowedMockOrigin }),
          /SSRF_BLOCKED/,
          trap,
        );
      }
      assert.equal(mocks.media.ssrfTrapHits.length, 0, 'SSRF trap endpoint must never be reached');

      // HTML bait must also not leave partial .tmp or video files
      const baitRes = await safeDownloadWithSsrfGuard(`${baseUrls.media}/video/sample.mp4?bait=html`, { allowedMockOrigin });
      assert.ok((baitRes.headers.get('content-type') || '').includes('text/html'));
      assert.deepEqual(fs.readdirSync(mediaDir), [], 'Blocked SSRF/bait downloads must leave mediaDir empty');

      if (ctx.mode === 'app') {
        await ensureWorkbenchAppMode(ctx, {
          route: '/#/benchmark',
          seedOverrides: {
            benchmarkVideos: [
              {
                id: 'bvid_bait_t3',
                platform: 'B站',
                sourceUrl: `${baseUrls.media}/video/bait.mp4?bait=html`,
                canonicalId: 'BV1baitT3',
                author: '测试对标频道',
                title: 'Bait HTML 拒绝测试',
                downloadState: 'pending',
              },
              {
                id: 'bvid_ssrf_t3',
                platform: 'B站',
                sourceUrl: 'http://169.254.169.254/latest/meta-data/',
                canonicalId: 'BV1ssrfT3',
                author: '测试对标频道',
                title: 'SSRF 拦截测试',
                downloadState: 'pending',
              },
            ],
          },
          uiAssertions: async (page) => {
            await page.click('[data-testid="benchmark-video-row-bvid_bait_t3"]');
            await page.click('[data-testid="benchmark-download-btn"]');
            const failedStrip = page.locator('[data-testid="benchmark-failed-strip"]');
            await failedStrip.waitFor({ state: 'visible', timeout: 5000 });
            assert.match(await failedStrip.innerText(), /非法的视频响应类型|暂未下载成功/);
            assert.equal(await page.locator('[data-testid="benchmark-video-player"]').count(), 0);

            const ssrfErr = await page.evaluate(async () => {
              try {
                await window.__INCHWISE_MOCK_BRIDGE__.invoke('download_benchmark_video', { videoId: 'bvid_ssrf_t3' });
                return null;
              } catch (e) {
                return String(e?.message || e);
              }
            });
            assert.match(ssrfErr || '', /SSRF_BLOCKED/);
            assert.equal(mocks.media.ssrfTrapHits.length, 0);
          },
        });
      }

      const afterFp = ctx.guards.captureStateFingerprint(targetPath);
      const cmp = ctx.guards.compareStateFingerprints({ s: beforeFp }, { s: afterFp });
      assert.equal(cmp.ok, true, 'SSRF rejection must never mutate state.json');
      ctx.assert.canonicalParity(loadJson(targetPath), hash, 'post-ssrf-state');

      return 'SSRF traps blocked (0 hits), 0 temp residue & state.json SHA-256 unchanged';
    },
  },

  // Pair 20: FI-17 x FI-10 (primary FI-17)
  {
    id: 'FI-17-T3-01',
    feature: 'FI-17',
    tier: 3,
    title: 'FI-17 x FI-10: Repo privacy/personal-path scan + credential error redaction anti-leak linkage',
    tags: ['tier3', 'pairwise', 'FI-17', 'FI-10'],
    async run(ctx) {
      // 1. Verify test/desktop-e2e passes secret scan
      const suiteScan = ctx.guards.scanDirectoryForSecrets(TEST_DESKTOP_E2E_DIR);
      assert.equal(suiteScan.ok, true, `Secrets in test/desktop-e2e: ${JSON.stringify(suiteScan.findings)}`);

      // 2. Runtime-constructed secret & personal path probes caught by scanners
      const probeDir = ctx.sandbox.makeTempDir('t3-fi17-fi10');
      const liveMonid = `${['monid', 'live', ''].join('_')}PairwiseProbe99`;
      const skDeepSeek = ['sk-', 'proj-', 'PairwiseSecretProbe123456'].join('');
      const personalHome = ['', 'Users', 'alice', '.config', 'inchwise-dev', 'monid_api_key'].join('/');
      fs.writeFileSync(path.join(probeDir, 'leak-probe.log'), `${liveMonid}\n${skDeepSeek}\n${personalHome}\n`, 'utf8');

      const probeScan = ctx.guards.scanDirectoryForSecrets(probeDir);
      assert.equal(probeScan.ok, false);
      const rules = new Set(probeScan.findings.map((f) => f.rule));
      assert.ok(rules.has('monid-live-prefix') && rules.has('openai-or-deepseek-key') && rules.has('real-monid-key-path'));
      assert.ok(scanPersonalPaths(probeDir, ['leak-probe.log']).length >= 1);

      // 3. Simulated CredentialStore 401 error redaction ensures zero leak in logs or UI messages
      const redact = (msg) => String(msg)
        .replace(new RegExp(liveMonid, 'g'), '[REDACTED]')
        .replace(new RegExp(skDeepSeek, 'g'), '[REDACTED]');
      const safeErr = redact(`HTTP 401 unauthorized for ${liveMonid} and ${skDeepSeek}`);
      ctx.assert.noSensitiveLeak(safeErr, [liveMonid, skDeepSeek], 'cred-redacted-error');

      // 4. Clean .env.example validation
      const cleanEnv = 'MONID_API_KEY=\nTIKHUB_API_KEY=\nDEEPSEEK_API_KEY=\nOPENAI_API_KEY=\nOPENAI_API_BASE=https://api.deepseek.com\n';
      validateEnvExample(cleanEnv);

      if (ctx.mode === 'app') {
        const realEnv = path.join(REPO_ROOT, '.env.example');
        assert.equal(fs.existsSync(realEnv), true, 'Missing .env.example in --mode app');
        validateEnvExample(fs.readFileSync(realEnv, 'utf8'));
        assert.deepEqual(scanDesktopSourceForLeaks(path.join(REPO_ROOT, 'desktop')), []);

        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          monidConfigured: false,
          tikhubConfigured: false,
          aiConfigured: false,
        });
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          const dialog = page.locator('[data-testid="byok-wizard-dialog"]');
          if (!(await dialog.evaluate((el) => el.hasAttribute('open')).catch(() => false))) {
            await page.click('[data-testid="goto-configure-key"]');
          }
          await dialog.waitFor({ state: 'visible', timeout: 5000 });
          await page.click('[data-testid="gateway-option-monid"]');
          await page.getByLabel('Monid API Key').fill(liveMonid);
          ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 401, body: { error: { code: 'UNAUTHORIZED' } } });
          try {
            await page.click('[data-testid="test-gateway-btn"]');
            await page.waitForFunction(
              () => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('401'),
              null,
              { timeout: 5000 },
            );
            const fb = await page.textContent('[data-testid="gateway-test-feedback"]');
            ctx.assert.noSensitiveLeak(fb, [liveMonid], 'fi17-fi10-wizard-401');
            const bodyText = await page.evaluate(() => document.body.innerText);
            assert.equal(bodyText.includes(liveMonid), false);
          } finally {
            ctx.mocks.mocks.monid.clearFaults();
          }
        });
      }

      return `scanned ${suiteScan.filesScanned} e2e files clean + 3 leak rules & credential redaction verified`;
    },
  },
];
