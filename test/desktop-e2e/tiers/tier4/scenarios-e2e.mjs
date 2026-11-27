import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import {
  buildAppSeedFromDomainBWorkspace,
  buildAppSeedFromTrayPayload,
  buildAppSeedFromWorkbenchState,
  localCivilDateKey,
} from '../../lib/app-mock-bridge.mjs';
import {
  analyzeTray18x18Pixels,
  auditSketchbookPage,
  buildEmptyArtSvg,
  buildMenuBarTray18Svg,
  buildSketchbookCss,
  createThemeSwitchDebouncer,
  loadDomainBFixtures,
  openDomainBPage,
  parseIcns,
  parseIco,
  parsePng,
  renderSvgInPlaywrightCanvas,
  resolveMacosBundleIconStrategy,
  resolveWindowsAppsUseLightTheme,
  validateIcoCompleteness,
  verifyEmptyStateArts,
  verifyTrayCardPage,
} from '../../lib/domain-b-visual-ext.mjs';
import { computeContrastRatio } from '../../lib/visual.mjs';
import { atomicWriteState, recoverStateFromWorkspace } from '../tier1/domain-a-fi01-03-state.mjs';
import { appendWeChatToken, unwrapMonidOutput } from '../tier1/domain-a-fi05-07-gateways.mjs';
import { decideDailyRefresh, sanitizeCommentsForAi } from '../tier1/domain-a-fi08-10-media-cred-ai.mjs';
import { buildTrayCardHtml } from '../tier1/domain-b-fi13-tray-card.mjs';
import {
  buildWorkbenchSketchbookHtml,
  computeReviewProgress,
  createPlayerControlsModel,
  ensureWorkbenchAppMode,
  extractBenchmarkTimestamps,
  extractBenchmarkVideoLink,
  extractLocalCommentInsights,
  reconcileSchedules,
  stepReviewSelection,
  updateSchedule,
} from '../tier1/domain-c-fi14-workbench.mjs';
import {
  scanPersonalPaths,
  validateBilingualReadmes,
  validateEnvExample,
  validateReleaseWorkflowYaml,
  validateSidecarExampleJson,
} from '../tier1/domain-c-fi17-oss-release.mjs';
import { isPrivateOrLinkLocalHost } from '../tier2/domain-c-fi14-workbench.mjs';
import { scanDesktopSourceForLeaks } from '../tier2/domain-c-fi17-oss-release.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../../../..');
const TEST_DESKTOP_E2E_DIR = path.join(REPO_ROOT, 'test', 'desktop-e2e');
const SIDECAR_SRC = path.join(REPO_ROOT, 'sidecar', 'src');

const TINY_PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  'base64',
);

function loadJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function cloneJson(obj) {
  return JSON.parse(JSON.stringify(obj));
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
    const err = new Error(`Monid POST /v1/run HTTP ${initRes.status}`);
    err.status = initRes.status;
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
  throw new Error(`Monid run ${runId} exceeded polls`);
}

function parseAtomEntries(xmlBytes) {
  if (xmlBytes.length > 2 * 1024 * 1024) {
    throw new Error(`RSS_OVERSIZE:${xmlBytes.length}`);
  }
  const xml = xmlBytes.toString('utf8');
  if (/<!DOCTYPE|<!ENTITY/i.test(xml)) {
    throw new Error('XML_EXTERNAL_ENTITY_BLOCKED');
  }
  const out = [];
  for (const m of xml.matchAll(/<entry>([\s\S]*?)<\/entry>/g)) {
    const blk = m[1];
    out.push({
      videoId: blk.match(/<yt:videoId>([^<]+)<\/yt:videoId>/)?.[1] || '',
      href: blk.match(/<link[^>]*href="([^"]+)"/)?.[1] || '',
      publishedAt: blk.match(/<published>([^<]+)<\/published>/)?.[1] || '',
      views: Number(blk.match(/<media:statistics[^>]*views="(\d+)"/)?.[1] || 0),
      likes: Number(blk.match(/<media:starRating[^>]*count="(\d+)"/)?.[1] || 0),
    });
  }
  return out;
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

function buildOnboardingAndFirstAccountHtml({ theme = 'light', mockUrls = {}, badKey = '' } = {}) {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="${theme}">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar"><div style="font-weight:700;">积微 Inchwise</div></aside>
      <main class="main-stage">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <section class="sketch-card" data-card data-testid="t4-01-wizard">
            <h1 style="margin:0 0 8px;">首次启动 2 步 BYOK 向导</h1>
            <div id="step1">
              <div class="field">
                <label for="mKey">Monid API Key</label>
                <input id="mKey" data-testid="t401-monid-key" type="password" value="${badKey}" />
              </div>
              <div class="row-flex">
                <button type="button" id="testM" data-testid="t401-test-monid">测试连接</button>
                <button type="button" id="nextStep" data-testid="t401-next">下一步 →</button>
              </div>
              <div id="mStatus" data-testid="t401-monid-status" class="muted" style="margin-top:6px;">idle</div>
            </div>
            <div id="step2" hidden>
              <div class="field">
                <label for="dKey">DeepSeek API Key</label>
                <input id="dKey" data-testid="t401-ds-key" type="password" value="sk-mock-placeholder-0001" />
              </div>
              <div class="row-flex">
                <button type="button" id="testD" data-testid="t401-test-ds">测试 AI</button>
                <button type="button" id="finishW" data-testid="t401-finish">完成向导</button>
              </div>
              <div id="dStatus" data-testid="t401-ds-status" class="muted" style="margin-top:6px;">idle</div>
            </div>
            <div id="addAccountPanel" data-testid="t401-bind-panel" hidden>
              <div class="row-flex">
                <input id="biliMid" data-testid="t401-bili-mid" type="text" value="10000001" aria-label="B站UID" />
                <button type="button" id="bindBtn" class="btn-primary" data-primary="true" data-testid="t401-bind-btn">添加首个 B站账号</button>
              </div>
              <div id="boundSummary" data-testid="t401-bound-summary" data-stat style="margin-top:8px;">0</div>
            </div>
          </section>
        </div>
      </main>
    </div>
    <script>
      const MONID_BASE = ${JSON.stringify(mockUrls.monid || '')};
      const DS_BASE = ${JSON.stringify(mockUrls.deepseek || '')};
      document.getElementById('testM').addEventListener('click', async () => {
        const key = document.getElementById('mKey').value.trim();
        const r = await fetch(MONID_BASE + '/v1/wallet/balance', { headers: { Authorization: 'Bearer ' + key } });
        if (!r.ok) {
          document.getElementById('mStatus').textContent = '连接失败 HTTP ' + r.status;
          return;
        }
        const b = await r.json();
        document.getElementById('mStatus').textContent = '已连接 · 余额 $' + Number(b.balanceUsd).toFixed(2);
      });
      document.getElementById('nextStep').addEventListener('click', () => {
        document.getElementById('step1').hidden = true;
        document.getElementById('step2').hidden = false;
      });
      document.getElementById('testD').addEventListener('click', async () => {
        const key = document.getElementById('dKey').value.trim();
        const r = await fetch(DS_BASE + '/models', { headers: { Authorization: 'Bearer ' + key } });
        const d = await r.json();
        document.getElementById('dStatus').textContent = 'AI 就绪 · 模型 ' + d.data.length;
      });
      document.getElementById('finishW').addEventListener('click', () => {
        document.getElementById('step2').hidden = true;
        document.getElementById('addAccountPanel').hidden = false;
      });
      document.getElementById('bindBtn').addEventListener('click', async () => {
        const key = document.getElementById('mKey').value.trim();
        const mid = document.getElementById('biliMid').value.trim();
        const init = await fetch(MONID_BASE + '/v1/run', {
          method: 'POST',
          headers: { Authorization: 'Bearer ' + key, 'Content-Type': 'application/json' },
          body: JSON.stringify({ endpoint: '/api/v1/bilibili/web/fetch_user_relation_stat', input: { queryParams: { vmid: mid } } }),
        });
        const run = await init.json();
        const poll = await fetch(MONID_BASE + '/v1/runs/' + run.runId, { headers: { Authorization: 'Bearer ' + key } });
        const done = await poll.json();
        window.__firstBoundFollowers = done.output.follower;
        document.getElementById('boundSummary').textContent = '已绑定 B站 · ' + done.output.follower.toLocaleString('en-US') + ' 粉';
      });
    </script>
  </body>
  </html>`;
}

export const cases = [
  // T4-01
  {
    id: 'FI-11-T4-01',
    feature: 'FI-11',
    tier: 4,
    title: 'T4-01: First-launch 2-step BYOK wizard -> Monid/DeepSeek connection test -> add first account & persist state.json v2',
    tags: ['tier4', 'e2e', 'FI-04', 'FI-10', 'FI-11', 'FI-12'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('t4-01-onboarding');
      const credPath = path.join(rootDir, 'credentials.json');
      const badProbe = ['monid', 'live', 'bad_onboarding_01'].join('_');
      let boundFollowers = 12450;

      if (ctx.mode === 'app') {
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        const emptySeed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: false,
          monidConfigured: false,
          tikhubConfigured: false,
          aiConfigured: false,
        });

        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'light',
          useMockBridge: true,
          seed: emptySeed,
        }, async (page) => {
          const dialog = page.locator('[data-testid="byok-wizard-dialog"]');
          if (!(await dialog.evaluate((el) => el.hasAttribute('open')).catch(() => false))) {
            await page.click('[data-testid="goto-configure-key"]');
          }
          await dialog.waitFor({ state: 'visible', timeout: 5000 });
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });

          // Step 1: 401 fault redaction + valid Monid balance ($18.75)
          await page.click('[data-testid="gateway-option-monid"]');
          await page.getByLabel('Monid API Key').fill(badProbe);
          ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 401, body: { error: { code: 'UNAUTHORIZED' } } });
          try {
            await page.click('[data-testid="test-gateway-btn"]');
            await page.waitForFunction(
              () => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('401'),
              null,
              { timeout: 5000 },
            );
            const errText = await page.textContent('[data-testid="gateway-test-feedback"]');
            ctx.assert.noSensitiveLeak(errText, [badProbe], 't401-401');
            const body401 = await page.evaluate(() => document.body.innerText);
            assert.equal(body401.includes(badProbe), false, '401 DOM must never echo plaintext key');
          } finally {
            ctx.mocks.mocks.monid.clearFaults();
          }

          await page.getByLabel('Monid API Key').fill(ctx.mocks.env.MONID_API_KEY);
          await page.click('[data-testid="test-gateway-btn"]');
          await page.waitForFunction(
            () => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('18.75'),
            null,
            { timeout: 5000 },
          );

          // Step 2: DeepSeek connection test + complete wizard
          await page.click('[data-testid="wizard-next-step"]');
          await page.waitForSelector('[data-testid="test-ai-btn"]', { state: 'visible' });
          await page.getByLabel('Base URL').fill(ctx.mocks.baseUrls.deepseek);
          await page.getByLabel('模型名称（Model）').fill('deepseek-flash');
          await page.getByLabel('API Key').fill(ctx.mocks.env.DEEPSEEK_API_KEY);
          await page.click('[data-testid="test-ai-btn"]');
          await page.waitForFunction(
            () => document.querySelector('[data-testid="ai-test-feedback"]')?.textContent?.includes('模型数 2'),
            null,
            { timeout: 5000 },
          );
          await page.click('[data-testid="wizard-complete"]');
          await page.waitForFunction(() => {
            const dlg = document.querySelector('[data-testid="byok-wizard-dialog"]');
            return !dlg || !dlg.hasAttribute('open');
          });

          // Navigate to /#/accounts -> AccountConnectModal bind first B站 account (10000001)
          await page.click('[data-testid="nav-item-accounts"]');
          await page.click('[data-testid="accounts-header-create-btn"]');
          const connectModal = page.locator('[data-testid="account-connect-modal"]');
          await connectModal.waitFor({ state: 'visible', timeout: 5000 });
          await page.fill('[data-testid="connect-brand-input"]', '示例品牌A');
          await page.click('[data-testid="platform-tile-B站"]');
          await page.fill('[data-testid="connect-lookup-input"]', '10000001');
          await page.click('[data-testid="connect-lookup-btn"]');
          await page.waitForSelector('[data-testid="connect-candidate-preview"]', { state: 'visible', timeout: 5000 });
          await page.click('[data-testid="connect-confirm-btn"]');
          await page.waitForFunction(() => {
            const m = document.querySelector('[data-testid="account-connect-modal"]');
            return !m || !m.hasAttribute('open');
          });

          await page.waitForFunction(
            () => {
              const txt = document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '';
              return txt.includes('12,450') || txt.includes('12450');
            },
            null,
            { timeout: 8000 },
          );
          const snap = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          const activeSnap = (snap.accountSnapshots || []).find((s) => s.status === 'active');
          assert.ok(activeSnap && activeSnap.followers === 12450, `Expected bound 12450 followers, got: ${JSON.stringify(activeSnap)}`);
          boundFollowers = activeSnap.followers;

          // Verify Today total & Settings masked preview
          await page.click('[data-testid="nav-item-today"]');
          await page.waitForSelector('[data-testid="today-hero-total"]', { state: 'visible', timeout: 5000 });
          assert.equal((await page.textContent('[data-testid="today-hero-total"]')).trim(), '1.25 万');

          await page.click('[data-testid="nav-item-settings"]');
          await page.click('[data-testid="settings-tab-connections"]');
          await page.waitForSelector('[data-testid="monid-settings-box"]', { state: 'visible', timeout: 5000 });
          const monidBox = await page.textContent('[data-testid="monid-settings-box"]');
          assert.ok(monidBox.includes('...') && monidBox.includes('0001'), `Expected masked Monid preview, got: ${monidBox}`);
          ctx.assert.noSensitiveLeak(monidBox, [ctx.mocks.env.MONID_API_KEY], 't401-settings-monid-mask');
          const aiBox = await page.textContent('[data-testid="ai-settings-box"]');
          assert.ok(aiBox.includes('...') && aiBox.includes('0001'), `Expected masked AI preview, got: ${aiBox}`);
          ctx.assert.noSensitiveLeak(aiBox, [ctx.mocks.env.DEEPSEEK_API_KEY], 't401-settings-ai-mask');
        });

        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'dark',
          useMockBridge: true,
          seed: emptySeed,
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'dark', checkBackdrop: true, checkOverlap: true });
        });
      } else {
        for (const theme of ['light', 'dark']) {
          await openDomainBPage(ctx, {
            route: '/',
            html: buildOnboardingAndFirstAccountHtml({ theme, mockUrls: ctx.mocks.baseUrls, badKey: badProbe }),
            colorScheme: theme,
            useMockBridge: true,
          }, async (page) => {
            await auditSketchbookPage(page, { theme, checkBackdrop: true, checkOverlap: true });
            if (theme === 'light') {
              ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 401, body: { error: { code: 'UNAUTHORIZED' } } });
              await page.click('[data-testid="t401-test-monid"]');
              await page.waitForFunction(() => document.querySelector('[data-testid="t401-monid-status"]').textContent.includes('401'));
              ctx.assert.noSensitiveLeak(await page.textContent('[data-testid="t401-monid-status"]'), [badProbe], 't401-401');

              ctx.mocks.mocks.monid.clearFaults();
              await page.fill('[data-testid="t401-monid-key"]', ctx.mocks.env.MONID_API_KEY);
              await page.click('[data-testid="t401-test-monid"]');
              await page.waitForFunction(() => document.querySelector('[data-testid="t401-monid-status"]').textContent.includes('18.75'));

              await page.click('[data-testid="t401-next"]');
              await page.click('[data-testid="t401-test-ds"]');
              await page.waitForFunction(() => document.querySelector('[data-testid="t401-ds-status"]').textContent.includes('模型 2'));

              await page.click('[data-testid="t401-finish"]');
              await page.click('[data-testid="t401-bind-btn"]');
              await page.waitForFunction(() => document.querySelector('[data-testid="t401-bound-summary"]').textContent.includes('12,450'));
              boundFollowers = await page.evaluate(() => window.__firstBoundFollowers);
            }
          });
        }
      }

      // Persist 0600 credentials & v2 state.json in --root sandbox, verify Swift CanonicalJSON parity
      fs.writeFileSync(credPath, JSON.stringify({
        monidApiKey: ctx.mocks.env.MONID_API_KEY,
        deepseekApiKey: ctx.mocks.env.DEEPSEEK_API_KEY,
      }), { mode: 0o600 });
      const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      base.revision += 1;
      base.accountSnapshots[0].followers = boundFollowers;
      const { targetPath, hash } = atomicWriteState(rootDir, base, { canonical: ctx.canonical });
      const persisted = loadJson(targetPath);
      ctx.assert.stateV2Envelope(persisted, 't4-01-state');
      ctx.assert.canonicalParity(persisted, hash, 't4-01-state');

      const swift = ctx.canonical.computeSwiftCanonicalHash(targetPath);
      if (swift.available) {
        assert.equal(swift.hash, hash);
      }

      if (ctx.mode === 'app') {
        await ctx.appDriver.verifyBinaryLaunchContract();
        if (ctx.appDriver.appBin) {
          const expRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, ['--root', rootDir, '--export', 'accounts'], {
            cwd: rootDir,
            timeoutMs: 15000,
          });
          assert.equal(expRes.status, 0, expRes.stderr);
          assert.equal(JSON.parse(expRes.stdout).ok, true);

          const addRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
            '--root', rootDir,
            'account', 'snapshot', 'add',
            '--account', base.accounts[0].id,
            '--date', '2026-11-26',
            '--followers', String(boundFollowers),
            '--source', 'browser:chrome',
          ], { cwd: rootDir, timeoutMs: 15000 });
          assert.equal(addRes.status, 0, addRes.stderr || addRes.stdout);
          const rustPersisted = loadJson(targetPath);
          ctx.assert.canonicalParity(rustPersisted, null, 't4-01-rust-parity');
          const rustSwift = ctx.canonical.computeSwiftCanonicalHash(targetPath);
          if (rustSwift.available) {
            assert.equal(rustSwift.hash, rustPersisted.coreMeta.stateHash);
          }
        }
      }
      return `T4-01 onboarding bound ${boundFollowers} followers, stateHash=${hash.slice(0, 18)}...`;
    },
  },

  // T4-02
  {
    id: 'FI-06-T4-02',
    feature: 'FI-06',
    tier: 4,
    title: 'T4-02: Multi-platform morning 09:00 refresh (6 platforms) with Monid->TikHub auto-fallback, quota & cover cache',
    tags: ['tier4', 'e2e', 'FI-05', 'FI-06', 'FI-07', 'FI-08', 'FI-12'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const rootDir = ctx.sandbox.makeRootDir('t4-02-morning');
      const cacheDir = path.join(rootDir, 'image-cache');
      const quotaPath = path.join(rootDir, 'quota-2026-11.json');
      fs.mkdirSync(cacheDir, { recursive: true, mode: 0o700 });
      fs.writeFileSync(quotaPath, JSON.stringify({ month: '2026-11', used: 0, limit: 5000 }), { mode: 0o600 });

      // Morning 09:00 scheduler decision in production mode
      assert.equal(decideDailyRefresh({ isIsolatedRoot: false, usesKeychain: true, enabled: true, nowMs: Date.UTC(2026, 10, 26, 9, 0, 0) }), 'refresh');

      if (ctx.mode === 'app') {
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        const tier34 = loadJson(path.join(ctx.fixturesDir, 'tier34-scenarios.json'));
        const sixAccounts = tier34.brandWorkspace.accounts;
        const yday = localCivilDateKey(-1);

        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: false,
          withWorks: false,
          monidConfigured: true,
          tikhubConfigured: true,
          dataSource: 'auto',
        });
        seed.accounts = sixAccounts.map((a) => ({
          id: a.id,
          brand: a.brand,
          platform: a.platform,
          displayName: a.displayName,
          url: `https://example.com/${a.id}`,
          enabled: true,
          notes: '',
          avatarUrl: null,
        }));
        for (const a of sixAccounts) {
          seed.platformBindings[a.id] = {
            id: a.platform === 'TikTok' ? 'tiktok_mock_01' : a.handle,
            platform: a.platform,
          };
          seed.accountSnapshots.push({
            id: `snap_yday_${a.id}`,
            accountId: a.id,
            date: yday,
            followers: Math.max(0, a.followers - a.todayDelta),
            views: null,
            likes: null,
            works: null,
            source: 'monid',
            capturedAt: `${yday}T09:00:00Z`,
            status: 'active',
            submittedBy: 'gateway',
            submittedAt: `${yday}T09:00:00Z`,
            decidedAt: `${yday}T09:00:00Z`,
            previousValuesNote: '',
          });
        }

        mocks.monid.reset();
        mocks.tikhub.reset();
        mocks.media.reset();
        mocks.monid.setFault('/api/v1/youtube/web_v2/get_channel_description', { status: 402 });
        mocks.monid.setFault('/api/v1/tiktok/web/fetch_user_profile', { providerHttpStatus: 500 });

        let totalFollowers = 0;
        let fallbackUsed = 0;
        try {
          await openDomainBPage(ctx, {
            route: '/',
            colorScheme: 'light',
            useMockBridge: true,
            seed,
          }, async (page) => {
            await page.click('[data-testid="today-refresh-all-btn"]');
            await page.waitForSelector('[data-testid="today-refresh-summary"]', { state: 'visible', timeout: 10000 });
            await page.waitForFunction(
              () => document.querySelector('[data-testid="today-hero-total"]')?.textContent?.trim() === '26.07 万',
              null,
              { timeout: 10000 },
            );

            assert.equal(mocks.monid.getRunCallCount('/api/v1/youtube/web_v2/get_channel_description'), 1);
            assert.equal(mocks.monid.getRunCallCount('/api/v1/tiktok/web/fetch_user_profile'), 1);

            const usage = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_tikhub_monthly_usage'));
            fallbackUsed = usage.used;
            assert.equal(fallbackUsed, 2, `Expected 2 TikHub fallback calls, got ${fallbackUsed}`);

            const snap = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
            const todayKey = localCivilDateKey(0);
            const todaySnaps = (snap.accountSnapshots || []).filter((s) => s.status === 'active' && s.date === todayKey);
            assert.equal(todaySnaps.length, 6, `Expected 6 active snapshots today, got ${todaySnaps.length}`);
            totalFollowers = todaySnaps.reduce((sum, s) => sum + s.followers, 0);
            assert.equal(totalFollowers, 260650);

            const reqBefore = mocks.media.requests.length;
            const cached = await page.evaluate(
              (u) => window.__INCHWISE_MOCK_BRIDGE__.invoke('ensure_cached_image', {
                folder: 'workCovers',
                key: 'morning_wx',
                url: u,
              }),
              `${baseUrls.media}/image/morning_wx.png?requireReferer=wechat`,
            );
            assert.equal(cached.relativePath, 'covers/works/morning_wx.png');
            assert.equal(mocks.media.requests.length, reqBefore + 2);
            assert.equal(mocks.media.requests.at(-1)?.headers?.referer, 'https://channels.weixin.qq.com/');

            await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          });
        } finally {
          mocks.monid.clearFaults();
        }

        return `T4-02 6 platforms refreshed (total=${totalFollowers}, fallback quota=${fallbackUsed})`;
      }

      // Inject 402 on YouTube and provider 500 on TikTok in Monid -> must fallback to TikHub without retrying POST /v1/run
      mocks.monid.setFault('/api/v1/youtube/web_v2/get_channel_description', { status: 402 });
      mocks.monid.setFault('/api/v1/tiktok/web/fetch_user_profile', { providerHttpStatus: 500 });

      const platformCalls = [
        { p: 'B站', ep: '/api/v1/bilibili/web/fetch_user_relation_stat', q: { vmid: '10000001' }, m: 'GET', extract: (d) => d.follower },
        { p: '小红书', ep: '/api/v1/xiaohongshu/app_v2/get_user_info', q: { user_id: '640000000000000001000001' }, m: 'GET', extract: (d) => d.fans },
        { p: '抖音', ep: '/api/v1/douyin/web/handler_user_profile', q: { sec_user_id: 'MS4wLjABAAAAmockDouyinSecUid0001' }, m: 'GET', extract: (d) => d.user.follower_count },
        { p: '视频号', ep: '/api/v1/wechat_channels/v2/fetch_user_profile', q: { username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder' }, m: 'POST', extract: (d) => d.contact.fans_count },
        { p: 'YouTube', ep: '/api/v1/youtube/web_v2/get_channel_description', q: { channel_id: 'UCmockChannel0000000001' }, m: 'GET', extract: (d) => d.channel_id ? 98400 : 0 },
        { p: 'TikTok', ep: '/api/v1/tiktok/web/fetch_user_profile', q: { uniqueId: 'tiktok_mock_01' }, m: 'GET', extract: (d) => d.userInfo.stats.followerCount },
      ];

      const collected = {};
      for (const item of platformCalls) {
        let data;
        let gateway = 'monid';
        try {
          const runRes = await runMonidAsync(baseUrls.monid, env.MONID_API_KEY, item.ep, item.m === 'POST' ? { body: item.q } : { queryParams: item.q });
          data = unwrapMonidOutput(runRes);
        } catch {
          gateway = 'tikhub';
          const res = await fetch(`${baseUrls.tikhub}${item.ep}${item.m === 'GET' ? `?${new URLSearchParams(item.q)}` : ''}`, {
            method: item.m,
            headers: {
              Authorization: `Bearer ${env.TIKHUB_API_KEY}`,
              ...(item.m === 'POST' ? { 'Content-Type': 'application/json' } : {}),
            },
            ...(item.m === 'POST' ? { body: JSON.stringify(item.q) } : {}),
          });
          ctx.assert.httpStatus(res, 200, `tikhub fallback ${item.p}`);
          data = (await res.json()).data;
          const q = loadJson(quotaPath);
          q.used += 1;
          fs.writeFileSync(quotaPath, JSON.stringify(q), { mode: 0o600 });
        }
        collected[item.p] = { gateway, followers: item.extract(data) };
      }

      assert.equal(collected['B站'].gateway, 'monid');
      assert.equal(collected['YouTube'].gateway, 'tikhub');
      assert.equal(collected['TikTok'].gateway, 'tikhub');
      assert.equal(mocks.monid.getRunCallCount('/api/v1/youtube/web_v2/get_channel_description'), 1);
      assert.equal(mocks.monid.getRunCallCount('/api/v1/tiktok/web/fetch_user_profile'), 1);

      // Cache cover with 403 Referer retry
      const coverRes = await fetch(`${baseUrls.media}/image/morning_wx.png?requireReferer=wechat`, {
        headers: { Referer: 'https://channels.weixin.qq.com/' },
      });
      ctx.assert.httpStatus(coverRes, 200, 'morning cover cache');
      fs.writeFileSync(path.join(cacheDir, 'wx_cover.img'), Buffer.from(await coverRes.arrayBuffer()), { mode: 0o600 });

      const totalFollowers = Object.values(collected).reduce((acc, x) => acc + x.followers, 0);
      await openDomainBPage(ctx, {
        route: '/',
        html: buildWorkbenchSketchbookHtml('light', '今天 · 早间全量刷新完成', totalFollowers.toLocaleString('en-US'), '刷新全部'),
        colorScheme: 'light',
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: false, checkOverlap: true });
      });

      return `T4-02 6 platforms refreshed (total=${totalFollowers}, fallback quota=${loadJson(quotaPath).used})`;
    },
  },

  // T4-03
  {
    id: 'FI-07-T4-03',
    feature: 'FI-07',
    tier: 4,
    title: 'T4-03: WeChat Channels QR binding + cover_url_token cache (403 Referer retry) + tray-card row jump',
    tags: ['tier4', 'e2e', 'FI-07', 'FI-08', 'FI-12', 'FI-13'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const rootDir = ctx.sandbox.makeRootDir('t4-03-wechat-tray');
      const cacheDir = path.join(rootDir, 'image-cache');
      fs.mkdirSync(cacheDir, { recursive: true, mode: 0o700 });

      const { sketchbook, trayCard } = loadDomainBFixtures(ctx.fixturesDir);

      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          monidConfigured: false,
          tikhubConfigured: true,
          dataSource: 'tikHub',
        });

        let boundUsername = '';
        await openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          await page.click('[data-testid="accounts-header-create-btn"]');
          const modal = page.locator('[data-testid="account-connect-modal"]');
          await modal.waitFor({ state: 'visible', timeout: 5000 });
          await page.click('[data-testid="platform-tile-视频号"]');
          await page.waitForSelector('[data-testid="open-wechat-sidecar-btn"]', { state: 'visible', timeout: 5000 });

          await page.fill('[data-testid="connect-lookup-input"]', '测试');
          await page.click('[data-testid="connect-lookup-btn"]');
          const preview = page.locator('[data-testid="connect-candidate-preview"]');
          await preview.waitFor({ state: 'visible', timeout: 5000 });
          const previewText = await preview.innerText();
          assert.ok(previewText.includes('v2_') && previewText.includes('@finder'), `Expected v2_...@finder candidate, got: ${previewText}`);
          assert.equal(previewText.includes('gh_'), false, 'gh_ legacy WeChat ID must be filtered out');
          const m = previewText.match(/(v2_[A-Za-z0-9_]+@finder)/);
          assert.ok(m, 'Missing v2_...@finder username in preview');
          boundUsername = m[1];

          await page.click('[data-testid="connect-confirm-btn"]');
          await page.waitForFunction(() => {
            const dlg = document.querySelector('[data-testid="account-connect-modal"]');
            return !dlg || !dlg.hasAttribute('open');
          });

          await page.waitForFunction(
            () => {
              const txt = document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '';
              return txt.includes('21,300') || txt.includes('21300');
            },
            null,
            { timeout: 8000 },
          );
          const snap = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          const wxAcc = (snap.accounts || []).find((a) => a.platform === '视频号');
          assert.ok(wxAcc, 'Created 视频号 account must exist');
          const wxWorks = snap.followerWorks?.[wxAcc.id] || [];
          assert.ok(wxWorks.length >= 1, 'Expected post-connect WeChat works');
          assert.equal(
            wxWorks[0].coverUrl,
            'https://finder.video.qq.com/251/20304/stodownload?m=mockcover1&token=mockTokenABC123',
          );

          const reqBefore = mocks.media.requests.length;
          const cachedWx = await page.evaluate(
            (u) => window.__INCHWISE_MOCK_BRIDGE__.invoke('ensure_cached_image', {
              folder: 'workCovers',
              key: 'wx_t403',
              url: u,
            }),
            `${baseUrls.media}/image/wx_t403.png?requireReferer=wechat`,
          );
          assert.equal(cachedWx.relativePath, 'covers/works/wx_t403.png');
          assert.equal(mocks.media.requests.length, reqBefore + 2);
          assert.equal(mocks.media.requests.at(-1)?.headers?.referer, 'https://channels.weixin.qq.com/');
        });

        await openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'dark',
          viewport: { width: 380, height: 500 },
          seed: buildAppSeedFromTrayPayload(trayCard.multiBrand),
        }, async (page) => {
          await verifyTrayCardPage(page, { theme: 'dark' });
          await page.click('[data-testid="tray-platform-row-视频号"]');
          await page.waitForFunction(() => Boolean(window.__INCHWISE_TRAY_NAV_EVENT__));
          const navState = await page.evaluate(() => ({
            event: window.__INCHWISE_TRAY_NAV_EVENT__,
            hidden: window.__INCHWISE_TRAY_HIDDEN__,
          }));
          assert.equal(navState.hidden, true);
          assert.deepEqual(navState.event, {
            brand: '示例品牌B',
            platform: '视频号',
            accountId: 'acc_wx_mock_01',
          });
        });

        return `T4-03 WeChat ${boundUsername} cover cached (403->200) + tray navigation verified`;
      }

      // 1. WeChat candidate filter + cover_url_token assembly
      const searchRes = await fetch(`${baseUrls.tikhub}/api/v1/wechat_search/v2/fetch_search`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ query: '测试' }),
      });
      const finder = (await searchRes.json()).data.accounts.find((a) => a.username.startsWith('v2_') && a.username.endsWith('@finder'));
      assert.ok(finder);

      const videosRes = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ username: finder.username }),
      });
      const media = (await videosRes.json()).data.object[0].objectDesc.media[0];
      const coverUrl = appendWeChatToken(media.cover_url, media.cover_url_token);
      assert.equal(coverUrl, 'https://finder.video.qq.com/251/20304/stodownload?m=mockcover1&token=mockTokenABC123');

      // 2. 403 Referer retry cache on Media Mock
      const r403 = await fetch(`${baseUrls.media}/image/wx_t403.png?requireReferer=wechat`);
      ctx.assert.httpStatus(r403, 403, 'wechat 403 before referer');
      const r200 = await fetch(`${baseUrls.media}/image/wx_t403.png?requireReferer=wechat`, {
        headers: { Referer: 'https://channels.weixin.qq.com/' },
      });
      ctx.assert.httpStatus(r200, 200, 'wechat 200 after referer');
      assert.equal(mocks.media.requests.length, 2);
      fs.writeFileSync(path.join(cacheDir, 'wx_t403.img'), Buffer.from(await r200.arrayBuffer()), { mode: 0o600 });

      // 3. Tray-card displays WeChat row and clicking navigates to that WeChat account
      await openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'dark' }),
        colorScheme: 'dark',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        await verifyTrayCardPage(page, { theme: 'dark' });
        await page.click('[data-testid="tray-row-acc_wx_mock_01"]');
        const nav = JSON.parse(await page.textContent('[data-testid="tray-nav-event"]'));
        assert.deepEqual(nav, {
          action: 'navigate',
          brand: '示例品牌B',
          platform: '视频号',
          accountId: 'acc_wx_mock_01',
        });
      });

      return `T4-03 WeChat ${finder.username} cover cached (403->200) + tray navigation verified`;
    },
  },

  // T4-04
  {
    id: 'FI-14-T4-04',
    feature: 'FI-14',
    tier: 4,
    title: 'T4-04: YouTube Shorts RSS zero-quota backfill + age-matched growth curve + 206 Range playback + DeepSeek AI insight fill',
    tags: ['tier4', 'e2e', 'FI-07', 'FI-09', 'FI-10', 'FI-14'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const rootDir = ctx.sandbox.makeRootDir('t4-04-yt-review');
      const aiSamples = loadJson(path.join(ctx.fixturesDir, 'ai-insights-samples.json'));

      // 1. YouTube Shorts Atom RSS 15-entry zero-quota backfill
      const rssRes = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001`);
      ctx.assert.httpStatus(rssRes, 200, 'yt rss');
      const entries = parseAtomEntries(Buffer.from(await rssRes.arrayBuffer()));
      assert.equal(entries.length, 15);
      const shorts = entries.filter((e) => e.href.includes('/shorts/'));
      assert.equal(shorts.length, 5);

      // 2. HTTP 206 Range stream playback check
      const r206 = await fetch(`${baseUrls.media}/video/sample.mp4`, { headers: { Range: 'bytes=0-255' } });
      ctx.assert.httpStatus(r206, 206, 't4-04 range 206');
      assert.equal((await r206.arrayBuffer()).byteLength, 256);

      // 3. Review keyboard stepping + textarea focus guard + completion celebration
      const reviewWorks = shorts.map((s) => ({ workID: s.videoId, id: s.videoId, title: s.videoId }));
      assert.equal(stepReviewSelection(reviewWorks, reviewWorks[0].workID, 1), reviewWorks[1].workID);
      assert.equal(stepReviewSelection(reviewWorks, reviewWorks[0].workID, 1, { focusedTagName: 'TEXTAREA' }), reviewWorks[0].workID);

      // 4. Local comment insight + DeepSeek PII-scrubbed AI insight one-click fill
      const fiveComments = [
        ...aiSamples.comments,
        { id: 'c4', author: 'AnonD', authorId: 'uid_991', text: '请问 Windows 端配置教程在哪？', likes: 12, replies: [] },
        { id: 'c5', author: 'AnonE', authorId: 'uid_992', text: '求 Windows 端配置教程，字号可以再大吗？', likes: 18, replies: [] },
      ];
      const localInsight = extractLocalCommentInsights(fiveComments);
      assert.ok(localInsight.entryCount >= 5 && localInsight.questionMatches.length === 2);

      const sanitized = sanitizeCommentsForAi(fiveComments);
      const dsRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ model: 'deepseek-chat', messages: [{ role: 'user', content: sanitized }] }),
      });
      ctx.assert.httpStatus(dsRes, 200, 'deepseek review insights');
      const insight = JSON.parse((await dsRes.json()).choices[0].message.content);
      assert.deepEqual(mocks.deepseek.findPrivacyLeaks(fiveComments), []);

      const reviews = {};
      for (const w of reviewWorks) {
        reviews[w.workID] = {
          shortcomings: '开场偏长',
          improvements: `【AI 评论洞察】${insight.nextImprovement}`,
          updatedAt: '2026-11-26T09:15:00Z',
        };
      }
      const prog = computeReviewProgress(reviewWorks, reviews);
      assert.equal(prog.celebration, '全部写完了 🎉');

      const state = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      state.workReviews = { ...state.workReviews, ...reviews };
      atomicWriteState(rootDir, state, { canonical: ctx.canonical });

      const ytWorksSeed = shorts.map((s, idx) => ({
        id: s.videoId,
        title: `Short ${s.videoId}`,
        caption: '',
        url: s.href,
        publishedAt: s.publishedAt,
        fetchedAt: new Date(Date.parse(s.publishedAt) + 2 * 86400 * 1000).toISOString(),
        views: idx === 0 ? 48000 : (s.views || 11000 + idx * 1000),
        likes: s.likes || 420,
        comments: 18,
        shares: 6,
        collects: 15,
        coverUrl: null,
        localCoverPath: null,
        authorName: 'MockCreatorYT',
        authorAvatarUrl: null,
      }));
      const ytGrowthMap = {};
      for (const w of ytWorksSeed) {
        const pubMs = Date.parse(w.publishedAt);
        ytGrowthMap[w.id] = [
          { at: new Date(pubMs + 12 * 3600 * 1000).toISOString(), values: { views: Math.round(w.views * 0.35), likes: Math.round(w.likes * 0.35) } },
          { at: new Date(pubMs + 48 * 3600 * 1000).toISOString(), values: { views: w.views, likes: w.likes } },
        ];
      }
      const seedWorkReviews = {};
      for (let i = 0; i < ytWorksSeed.length; i += 1) {
        if (i === 1) continue; // Keep second Short unreviewed so completing it triggers celebration
        const w = ytWorksSeed[i];
        seedWorkReviews[w.id] = {
          localVideoPath: i === 0 ? 'benchmarks/sample.mp4' : null,
          shortcomings: '开场偏长',
          improvements: i === 0 ? '' : '前3秒直接抛出结论',
          updatedAt: '2026-11-26T09:00:00Z',
          checklist: { step1Compare: 'done', step2Watch: 'done', step3Notes: 'done' },
        };
      }

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/review',
        seedOverrides: {
          accounts: [
            {
              id: 'acc_yt_mock_01',
              brand: '测试品牌甲',
              platform: 'YouTube',
              displayName: 'MockCreatorYT',
              handle: 'UCmockChannel0000000001',
              enabled: true,
            },
          ],
          followerWorks: { acc_yt_mock_01: ytWorksSeed },
          workReviews: seedWorkReviews,
          commentsByWork: {
            [ytWorksSeed[0].id]: {
              platform: 'YouTube',
              accountId: 'acc_yt_mock_01',
              workId: ytWorksSeed[0].id,
              fetchedAt: '2026-11-26T09:10:00Z',
              total: fiveComments.length,
              truncated: false,
              closed: false,
              comments: fiveComments,
            },
          },
          transform(target) {
            if (target.workGrowthHistory) {
              target.workGrowthHistory.acc_yt_mock_01 = ytGrowthMap;
            }
            if (target.followerWorkHistory) {
              target.followerWorkHistory.acc_yt_mock_01 = ytGrowthMap;
            }
          },
        },
        uiAssertions: async (page) => {
          const firstRow = page.locator(`[data-testid="review-row-${ytWorksSeed[0].id}"]`);
          await firstRow.waitFor({ state: 'visible', timeout: 5000 });
          await firstRow.click();

          await page.waitForSelector('[data-testid="review-growth-svg"]', { state: 'visible', timeout: 5000 });
          const growthSummary = await page.textContent('[data-testid="review-growth-summary"]');
          assert.match(growthSummary, /4\.8\s*万|48,000/, `Expected 4.8万 in growth summary, got: ${growthSummary}`);

          // Verify <video> src & 206 Range via CORS Bridge
          const videoEl = page.locator('[data-testid="review-video-player"]');
          await videoEl.waitFor({ state: 'visible', timeout: 5000 });
          const videoSrc = await videoEl.getAttribute('src');
          assert.ok(videoSrc && videoSrc.includes('/video/'), `Expected /video/ src, got: ${videoSrc}`);
          const rangeProbe = await page.evaluate(async (u) => {
            const res = await fetch(u, { headers: { Range: 'bytes=0-255' } });
            return {
              status: res.status,
              contentRange: res.headers.get('content-range'),
              acceptRanges: res.headers.get('accept-ranges'),
              bytes: (await res.arrayBuffer()).byteLength,
            };
          }, videoSrc);
          assert.equal(rangeProbe.status, 206);
          assert.equal(rangeProbe.acceptRanges, 'bytes');
          assert.match(rangeProbe.contentRange || '', /^bytes 0-255\//);
          assert.equal(rangeProbe.bytes, 256);

          // DeepSeek AI comment insights -> 0 PII -> one-click fill
          const dsBefore = mocks.deepseek.chatRequests.length;
          await page.click('[data-testid="review-comments-ai-btn"]');
          const fillBtn = page.locator('[data-testid="review-ai-fill-btn"]');
          await fillBtn.waitFor({ state: 'visible', timeout: 5000 });
          assert.ok(mocks.deepseek.chatRequests.length > dsBefore, 'Must call DeepSeek chat endpoint');
          assert.deepEqual(mocks.deepseek.findPrivacyLeaks(fiveComments), [], 'AI comment insights must scrub PII');
          await fillBtn.click();
          const impVal = await page.inputValue('[data-testid="review-improvements-textarea"]');
          assert.ok(impVal.includes('【AI 评论洞察】'), `Expected AI insight fill, got: ${impVal}`);

          // Textarea focus guard: ArrowDown must NOT switch row while textarea is focused
          await page.locator('[data-testid="review-improvements-textarea"]').focus();
          await page.keyboard.press('ArrowDown');
          assert.equal(await firstRow.getAttribute('data-selected'), 'true');

          // Click outside textarea to blur & flush autosave, then ArrowDown -> steps to 2nd Short & complete all 5
          await page.click('[data-testid="review-progress-title"]');
          await page.waitForFunction(
            () => document.querySelector('[data-testid="review-save-status"]')?.textContent?.includes('已保存'),
            null,
            { timeout: 5000 },
          );
          await page.keyboard.press('ArrowDown');
          const secondRow = page.locator(`[data-testid="review-row-${ytWorksSeed[1].id}"]`);
          await page.waitForFunction(
            (id) => document.querySelector(`[data-testid="review-row-${id}"]`)?.getAttribute('data-selected') === 'true',
            ytWorksSeed[1].id,
            { timeout: 5000 },
          );
          await page.fill('[data-testid="review-shortcomings-textarea"]', '开头可再精简');
          await page.click('[data-testid="review-progress-title"]');
          await page.waitForSelector('[data-testid="review-all-complete-banner"]', { state: 'visible', timeout: 5000 });
          const progressTitle = await page.textContent('[data-testid="review-progress-title"]');
          assert.ok(progressTitle.includes('5 / 5'), `Expected 5 / 5 reviewed, got: ${progressTitle}`);
          assert.ok((await page.textContent('[data-testid="review-page"]')).includes('全部写完了 🎉'));
          assert.equal(await secondRow.getAttribute('data-selected'), 'true');
        },
      });
      return `T4-04 Shorts=${shorts.length}, Range=256B, 0 PII leaks, ${prog.celebration}`;
    },
  },

  // T4-05
  {
    id: 'FI-14-T4-05',
    feature: 'FI-14',
    tier: 4,
    title: 'T4-05: Monthly schedule CRUD, multi-platform update & ±1 day auto-reconciliation closed loop (±2d excluded)',
    tags: ['tier4', 'e2e', 'FI-01', 'FI-12', 'FI-14'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('t4-05-schedule');
      const state = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      const fx = loadJson(path.join(ctx.fixturesDir, 'tier34-scenarios.json')).scheduleScenarios;

      const sched = { ...fx.initial, platforms: [...new Set(fx.initial.platforms)] };
      state.publishSchedules.push(sched);
      state.publishSchedules = updateSchedule(state.publishSchedules, sched.id, {
        title: '年终效率工具横评（终版）',
        platforms: ['B站', 'YouTube'],
      });

      const { matched, consumedWorkIDs } = reconcileSchedules(state.publishSchedules, fx.worksForReconcile);
      assert.equal(consumedWorkIDs.size, 1);
      assert.equal(matched[sched.id]['B站']?.workID, 'BV1reconcile01');
      assert.equal(matched[sched.id]['YouTube'], undefined, '±2 day delta must NOT auto-reconcile');

      state.publishSchedules = updateSchedule(state.publishSchedules, sched.id, {
        linkedWorkID: matched[sched.id]['B站'].workID,
        status: '已发布',
      });
      const { targetPath, hash } = atomicWriteState(rootDir, state, { canonical: ctx.canonical });
      ctx.assert.canonicalParity(loadJson(targetPath), hash, 't4-05-reconciled');

      if (ctx.mode !== 'app') {
        await openDomainBPage(ctx, {
          route: '/#/schedule',
          html: buildWorkbenchSketchbookHtml('light', '排期月历 · 2026年12月', '已对账 1 条 · 2026-12-31 ↔ 2027-01-01', '新建排期'),
          colorScheme: 'light',
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: false, checkOverlap: true });
        });
      }

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/schedule',
        seedOverrides: {
          accounts: [
            {
              id: 'acc_bili_mock_01',
              brand: '示例品牌A',
              platform: 'B站',
              displayName: '测试创作者B站',
              handle: '10000001',
              enabled: true,
            },
            {
              id: 'acc_yt_mock_01',
              brand: '示例品牌A',
              platform: 'YouTube',
              displayName: 'MockCreatorYT',
              handle: 'UCmockChannel0000000001',
              enabled: true,
            },
          ],
          publishSchedules: [],
          followerWorks: {
            acc_bili_mock_01: [
              {
                id: 'BV1reconcile01',
                title: '年终效率工具横评',
                caption: '',
                url: 'https://www.bilibili.com/video/BV1reconcile01',
                publishedAt: '2027-01-01T08:30:00Z',
                views: 18500,
                likes: 920,
                comments: 45,
                shares: 20,
                collects: 230,
                coverUrl: null,
                localCoverPath: null,
                authorName: '测试创作者B站',
                authorAvatarUrl: null,
              },
            ],
            acc_yt_mock_01: [
              {
                id: 'yt_out_of_window',
                title: '年终效率工具横评',
                caption: '',
                url: 'https://www.youtube.com/watch?v=yt_out_of_window',
                publishedAt: '2027-01-02T10:00:00Z',
                views: 9100,
                likes: 340,
                comments: 15,
                shares: 5,
                collects: 0,
                coverUrl: null,
                localCoverPath: null,
                authorName: 'MockCreatorYT',
                authorAvatarUrl: null,
              },
            ],
          },
        },
        uiAssertions: async (page) => {
          await page.locator('[data-testid="schedule-month-title"]').waitFor({ state: 'visible', timeout: 5000 });
          const now = new Date();
          const diffMonthsToDec2026 = (2026 - now.getFullYear()) * 12 + (12 - (now.getMonth() + 1));
          const stepBtn = diffMonthsToDec2026 >= 0 ? 'schedule-next-month' : 'schedule-prev-month';
          for (let i = 0; i < Math.abs(diffMonthsToDec2026); i += 1) {
            await page.click(`[data-testid="${stepBtn}"]`);
          }

          // Create schedule on 2026-12-31 for B站 + YouTube via ScheduleModal
          await page.click('[data-testid="calendar-cell-2026-12-31"]');
          await page.click('[data-testid="schedule-new-btn"]');
          const dlg = page.locator('[data-testid="schedule-modal-dialog"]');
          await dlg.waitFor({ state: 'visible', timeout: 5000 });
          await page.fill('[data-testid="schedule-title-input"]', '年终效率工具横评');
          assert.equal(await page.inputValue('[data-testid="schedule-day-input"]'), '2026-12-31');
          if ((await page.getAttribute('[data-testid="schedule-platform-B站"]', 'aria-pressed')) !== 'true') {
            await page.click('[data-testid="schedule-platform-B站"]');
          }
          if ((await page.getAttribute('[data-testid="schedule-platform-YouTube"]', 'aria-pressed')) !== 'true') {
            await page.click('[data-testid="schedule-platform-YouTube"]');
          }
          await page.click('[data-testid="schedule-modal-submit"]');
          await page.waitForFunction(() => !document.querySelector('[data-testid="schedule-modal-dialog"]')?.hasAttribute('open'));

          // Re-open edit modal and verify ±1d reconciliation (B站 matched, +2d YouTube excluded)
          const editBtn = page.locator('[data-testid^="edit-schedule-"]').first();
          await editBtn.waitFor({ state: 'visible', timeout: 5000 });
          await editBtn.click();
          const banner = page.locator('[data-testid="schedule-reconciled-banner"]');
          await banner.waitFor({ state: 'visible', timeout: 5000 });
          const bannerText = await banner.innerText();
          assert.ok(bannerText.includes('B站') && bannerText.includes('年终效率工具横评'), `Expected B站 +1d reconciliation, got: ${bannerText}`);
          assert.equal(bannerText.includes('YouTube'), false, '+2d YouTube slot must NOT auto-reconcile');

          // Update title & save
          await page.fill('[data-testid="schedule-title-input"]', '年终效率工具横评（终版）');
          await page.click('[data-testid="schedule-modal-submit"]');
          await page.waitForFunction(() => !document.querySelector('[data-testid="schedule-modal-dialog"]')?.hasAttribute('open'));

          // Verify 2027-01-02 YouTube work exists independently
          await page.click('[data-testid="schedule-next-month"]');
          await page.click('[data-testid="calendar-cell-2027-01-02"]');
          await page.locator('[data-testid="day-published-yt_out_of_window"]').waitFor({ state: 'visible', timeout: 5000 });

          // Delete schedule on 2026-12-31 via UI
          await page.click('[data-testid="schedule-prev-month"]');
          await page.click('[data-testid="calendar-cell-2026-12-31"]');
          await page.locator('[data-testid^="edit-schedule-"]').first().click();
          await page.click('[data-testid="schedule-modal-delete"]');
          await page.click('[data-testid="schedule-modal-confirm-delete"]');
          await page.waitForFunction(() => !document.querySelector('[data-testid="schedule-modal-dialog"]')?.hasAttribute('open'));
          assert.equal(await page.locator('[data-testid^="edit-schedule-"]').count(), 0);
        },
      });
      return `T4-05 ±1d reconciled BV1reconcile01, ±2d excluded, hash=${hash.slice(0, 18)}...`;
    },
  },

  // T4-06
  {
    id: 'FI-09-T4-06',
    feature: 'FI-09',
    tier: 4,
    title: 'T4-06: Benchmark paste-link (SSRF guard + yt-dlp fallback), Cmd+T timecodes, ASR + 5-module AI & convert-to-schedule',
    tags: ['tier4', 'e2e', 'FI-09', 'FI-10', 'FI-14'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const rootDir = ctx.sandbox.makeRootDir('t4-06-benchmark');
      const binDir = ctx.sandbox.makeTempDir('t4-06-bin');
      const mediaDir = path.join(rootDir, 'benchmark-media');
      fs.mkdirSync(mediaDir, { recursive: true, mode: 0o700 });

      // 1. Extract valid benchmark link & reject SSRF redirect
      const extracted = extractBenchmarkVideoLink('推荐学习 https://www.bilibili.com/video/BV1benchMock01/?spm_id_from=333');
      assert.equal(extracted.platform, 'B站');
      assert.equal(extracted.canonicalID, 'BV1benchMock01');

      const allowedMockOrigin = new URL(baseUrls.media).origin;
      await ctx.assert.throwsAsync(
        () => safeDownloadWithSsrfGuard(`${baseUrls.media}/redirect?target=ssrf-metadata`, { allowedMockOrigin }),
        /SSRF_BLOCKED_REDIRECT/,
      );
      assert.equal(mocks.media.ssrfTrapHits.length, 0);

      // 2. Direct stream HTML bait -> yt-dlp fallback shim
      const bait = await fetch(`${baseUrls.media}/video/sample.mp4?bait=html`);
      assert.ok((bait.headers.get('content-type') || '').includes('text/html'));
      const shim = path.join(binDir, 'yt-dlp');
      fs.writeFileSync(
        shim,
        `#!/bin/sh\nnode -e "const fs=require('fs');const out=process.argv[process.argv.indexOf('-o')+1];fs.writeFileSync(out, Buffer.from([0,0,0,0x18,0x66,0x74,0x79,0x70,0x6d,0x70,0x34,0x32]), {mode:0o600});" dummy "$@"\n`,
        { mode: 0o755 },
      );
      const outMp4 = path.join(mediaDir, 'bench_01.mp4');
      const ytdlpRes = await ctx.sandbox.runCmd(
        'yt-dlp',
        ['--max-filesize', '500M', '-o', outMp4, extracted.url],
        { env: ctx.sandbox.sanitizedChildEnv({ PATH: `${binDir}:${process.env.PATH || ''}` }) },
      );
      assert.equal(ytdlpRes.status, 0, ytdlpRes.stderr);
      assert.equal(fs.readFileSync(outMp4).subarray(4, 12).toString('ascii'), 'ftypmp42');

      // 3. Player controls + Cmd+T timecodes + WAV ASR + 5-module AI breakdown + convert to schedule
      const player = createPlayerControlsModel({ duration: 185 });
      player.setRate(1.5);
      player.seekTo(18);
      const benchNotes = player.insertTimecode('');
      assert.deepEqual(extractBenchmarkTimestamps(`${benchNotes}\n[12:99]`).map((s) => s.label), ['00:18']);

      const asrRes = await fetch(`${baseUrls.deepseek}/v1/tools/asr`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`, 'Content-Type': 'audio/wav' },
        body: buildMinimalWavBuffer(),
      });
      ctx.assert.httpStatus(asrRes, 200, 't4-06 asr');
      const { text: transcript } = await asrRes.json();

      const aiRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [{ role: 'user', content: `请按 5 模块拆解逐字稿：\n${transcript}` }],
        }),
      });
      ctx.assert.httpStatus(aiRes, 200, 't4-06 5-module');
      const breakdown = (await aiRes.json()).choices[0].message.content;
      assert.ok(breakdown.includes('1. 前 3 秒钩子') && breakdown.includes('5. 可迁移借鉴清单'));

      const state = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      state.publishSchedules.push({
        id: 'sched_from_t406',
        title: '对标拆解样片-迁移选题',
        brand: state.accounts[0].brand,
        platforms: [extracted.platform],
        scheduledDay: '2026-12-01',
        status: '待写稿',
        notes: `${benchNotes}\n\n${breakdown.slice(0, 400)}\n\n参考对标：${extracted.url}`,
        benchmarkVideoID: 'bvid_mock00000001',
        linkedWorkID: null,
      });
      const { hash } = atomicWriteState(rootDir, state, { canonical: ctx.canonical });

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/benchmark',
        seedOverrides: {
          accounts: [
            {
              id: 'acc_bili_t406',
              brand: state.accounts[0].brand,
              platform: 'B站',
              displayName: '测试创作者B站',
              handle: '10000001',
              enabled: true,
            },
          ],
          benchmarkVideos: [
            {
              id: 'bvid_bait_t406',
              platform: 'B站',
              sourceUrl: `${baseUrls.media}/video/bait.mp4?bait=html`,
              canonicalId: 'BV1baitT406',
              author: '测试对标频道',
              title: 'HTML 诱饵拒绝样本',
              downloadState: 'pending',
            },
            {
              id: 'bvid_ssrf_t406',
              platform: 'B站',
              sourceUrl: 'http://169.254.169.254/latest/meta-data/',
              canonicalId: 'BV1ssrfT406',
              author: '测试对标频道',
              title: 'SSRF 拦截样本',
              downloadState: 'pending',
            },
          ],
        },
        uiAssertions: async (page) => {
          // 1. Bait HTML rejected in UI + SSRF blocked in Bridge (0 trap hits)
          await page.click('[data-testid="benchmark-video-row-bvid_bait_t406"]');
          await page.click('[data-testid="benchmark-download-btn"]');
          const failedStrip = page.locator('[data-testid="benchmark-failed-strip"]');
          await failedStrip.waitFor({ state: 'visible', timeout: 5000 });
          assert.match(await failedStrip.innerText(), /非法的视频响应类型|暂未下载成功/);

          const ssrfErr = await page.evaluate(async () => {
            try {
              await window.__INCHWISE_MOCK_BRIDGE__.invoke('download_benchmark_video', { videoId: 'bvid_ssrf_t406' });
              return null;
            } catch (e) {
              return String(e?.message || e);
            }
          });
          assert.match(ssrfErr || '', /SSRF_BLOCKED/);
          assert.equal(mocks.media.ssrfTrapHits.length, 0);

          // 2. Paste-link quick add -> auto-download -> 1.5x / ±3s / Cmd+T timecodes
          await page.fill('[data-testid="benchmark-quick-link-input"]', '推荐学习 https://www.bilibili.com/video/BV1benchMock01/?spm_id_from=333');
          await page.click('[data-testid="benchmark-quick-add-btn"]');
          await page.waitForSelector('[data-testid="benchmark-video-player"]', { state: 'visible', timeout: 5000 });

          await page.click('[data-testid="benchmark-speed-1.5"]');
          assert.equal(await page.getAttribute('[data-testid="benchmark-speed-1.5"]', 'aria-pressed'), 'true');
          await page.click('[data-testid="benchmark-seek-forward"]');
          await page.click('[data-testid="benchmark-seek-back"]');
          await page.locator('[data-testid="benchmark-speed-1.5"]').focus();
          await page.keyboard.press('Meta+t');
          await page.waitForSelector('[data-testid="benchmark-timestamp-pills"] [data-testid^="timestamp-pill-"]', {
            state: 'visible',
            timeout: 5000,
          });
          const notesWithTc = await page.inputValue('[data-testid="benchmark-notes-textarea"]');
          assert.match(notesWithTc, /\[\d{2}:\d{2}\]/, `Expected [mm:ss] timecode, got: ${notesWithTc}`);

          // 3. ASR transcript + 5-module AI breakdown (assert exact [data-testid="benchmark-ai-breakdown-text"], NOT placeholder card)
          await page.click('[data-testid="study-tab-transcript"]');
          await page.click('[data-testid="benchmark-transcribe-btn"]');
          await page.waitForSelector('[data-testid="benchmark-transcript-text"]', { state: 'visible', timeout: 5000 });

          await page.click('[data-testid="study-tab-ai"]');
          await page.click('[data-testid="benchmark-ai-analyze-btn"]');
          const breakdownEl = page.locator('[data-testid="benchmark-ai-breakdown-text"]');
          await breakdownEl.waitFor({ state: 'visible', timeout: 5000 });
          const breakdownText = await breakdownEl.innerText();
          for (const modTitle of [
            '1. 前 3 秒钩子与留人机制',
            '2. 内容结构与节奏脉络',
            '3. 情绪转折与表达亮点',
            '4. 互动引导与转化设计',
            '5. 可迁移借鉴清单',
          ]) {
            assert.ok(breakdownText.includes(modTitle), `Breakdown missing ${modTitle}`);
          }

          // 4. Cross-page convert-to-schedule -> prefilled ScheduleModal -> submit & persist
          await page.click('[data-testid="benchmark-convert-schedule-btn"]');
          const schedModal = page.locator('[data-testid="schedule-modal-dialog"]');
          await schedModal.waitFor({ state: 'visible', timeout: 5000 });
          const prefillNotes = await page.inputValue('[data-testid="schedule-notes-input"]');
          assert.ok(prefillNotes.includes('【AI 结构拆解】') && prefillNotes.includes('BV1benchMock01'), `Expected prefilled notes, got: ${prefillNotes}`);
          await page.click('[data-testid="schedule-modal-submit"]');
          await page.waitForFunction(() => !document.querySelector('[data-testid="schedule-modal-dialog"]')?.hasAttribute('open'));
          const snapAfter = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          assert.ok((snapAfter.publishSchedules || []).some((s) => String(s.notes || '').includes('BV1benchMock01')));
        },
      });
      return `T4-06 yt-dlp fallback + ASR + 5-module AI -> schedule persisted (${hash.slice(0, 18)}...)`;
    },
  },

  // T4-07
  {
    id: 'FI-02-T4-07',
    feature: 'FI-02',
    tier: 4,
    title: 'T4-07: macOS <-> Windows state.json migration (Emoji/extra/safe-int/CRLF), Swift CanonicalJSON parity & crash recovery',
    tags: ['tier4', 'e2e', 'FI-01', 'FI-02', 'FI-03', 'FI-04'],
    async run(ctx) {
      const realBefore = ctx.guards.captureRealStateSet();
      const rootDir = ctx.sandbox.makeRootDir('t4-07-migration');
      const backupsDir = path.join(rootDir, 'backups');
      fs.mkdirSync(backupsDir, { recursive: true, mode: 0o700 });

      const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      const mig = loadJson(path.join(ctx.fixturesDir, 'tier34-scenarios.json')).crossPlatformMigration;
      const edge = loadJson(path.join(ctx.fixturesDir, 'state-edge-unicode.json'));

      base.revision = 12;
      base.extraCompatField = {
        ...base.extraCompatField,
        ...mig.extraCompat,
        utf16Edge: edge.utf16Edge,
        boundaryNumbers: [0, -0, 1e-7, 1e21, 9007199254740991, -9007199254740991, 9007199254740992],
      };

      const { hash } = atomicWriteState(rootDir, base, { canonical: ctx.canonical });
      const winCrlfPayload = `${JSON.stringify(loadJson(path.join(rootDir, 'state.json')), null, 2).replace(/\n/g, '\r\n')}\r\n`;
      const crlfParsed = JSON.parse(winCrlfPayload);
      assert.equal(ctx.canonical.canonicalStateHash(crlfParsed), hash);

      const swift = ctx.canonical.computeSwiftCanonicalHash(winCrlfPayload);
      if (swift.available) {
        assert.equal(swift.hash, hash, 'Swift CanonicalJSON mismatch on CRLF cross-platform state');
      }

      // Backup valid rev 12, plant forged rev 13 backup, corrupt primary state.json + pending-commit
      fs.writeFileSync(path.join(backupsDir, 'state-rev12.json'), winCrlfPayload, { mode: 0o600 });
      const forged = cloneJson(crlfParsed);
      forged.revision = 13;
      forged.coreMeta.revision = 13;
      forged.coreMeta.stateHash = 'sha256:0000000000000000000000000000000000000000000000000000000000000000';
      fs.writeFileSync(path.join(backupsDir, 'state-rev13-bad.json'), JSON.stringify(forged), { mode: 0o600 });

      const corrupt = loadJson(path.join(ctx.fixturesDir, 'state-corrupt-cases.json'));
      fs.writeFileSync(path.join(rootDir, 'state.json'), corrupt.truncatedJson, { mode: 0o600 });
      fs.writeFileSync(path.join(rootDir, 'pending-commit.json'), JSON.stringify({
        txId: 'tx_t407_01',
        afterHash: hash,
        event: { id: 'evt_t407_01', type: 'state.migrated', stateHash: hash },
      }), { mode: 0o600 });

      const rec = recoverStateFromWorkspace(rootDir, { canonical: ctx.canonical, assertApi: ctx.assert });
      assert.equal(rec.restoredRevision, 12);
      const restored = loadJson(path.join(rootDir, 'state.json'));
      ctx.assert.canonicalParity(restored, hash, 't4-07-restored');

      // Idempotent NDJSON replay
      const pending = loadJson(path.join(rootDir, 'pending-commit.json'));
      const eventsPath = path.join(rootDir, 'events.ndjson');
      const existingIds = new Set();
      if (!existingIds.has(pending.event.id)) {
        fs.appendFileSync(eventsPath, `${JSON.stringify(pending.event)}\n`, { mode: 0o600 });
        existingIds.add(pending.event.id);
      }
      fs.unlinkSync(path.join(rootDir, 'pending-commit.json'));
      assert.equal(fs.readFileSync(eventsPath, 'utf8').trim().split('\n').length, 1);

      if (ctx.mode === 'app') {
        await ctx.appDriver.verifyBinaryLaunchContract();
        if (ctx.appDriver.appBin) {
          // Real Rust WorkspaceStore CRLF migration + forged rev13 rejection + rev12 recovery + Swift parity
          const rustRoot = ctx.sandbox.makeRootDir('t4-07-rust-recovery');
          const rustBackups = path.join(rustRoot, 'backups');
          fs.mkdirSync(rustBackups, { recursive: true, mode: 0o700 });
          fs.writeFileSync(path.join(rustBackups, 'state-rev12.json'), winCrlfPayload, { mode: 0o600 });
          fs.writeFileSync(path.join(rustBackups, 'state-rev13-bad.json'), JSON.stringify(forged), { mode: 0o600 });
          fs.writeFileSync(path.join(rustRoot, 'state.json'), corrupt.truncatedJson, { mode: 0o600 });
          fs.writeFileSync(path.join(rustRoot, 'pending-commit.json'), JSON.stringify({
            ...corrupt.pendingCommit,
            previousCommits: [
              { event: { id: 'evt_rust_t407', type: 'state.migrated', beforeHash: hash, revision: 12, afterHash: hash } },
            ],
          }), { mode: 0o600 });

          const addRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
            '--root', rustRoot,
            'account', 'snapshot', 'add',
            '--account', base.accounts[0].id,
            '--date', '2026-11-26',
            '--followers', '12800',
            '--source', 'browser:chrome',
          ], { cwd: rustRoot, timeoutMs: 15000 });
          assert.equal(addRes.status, 0, addRes.stderr || addRes.stdout);

          const rustRestored = loadJson(path.join(rustRoot, 'state.json'));
          assert.equal(rustRestored.revision, 13, 'Rust must recover rev12 (rejecting forged rev13) and increment to 13');
          assert.ok(fs.readdirSync(rustRoot).some((f) => f.startsWith('corrupt-')), 'Rust must quarantine corrupt primary state.json');
          assert.deepEqual(rustRestored.extraCompatField.winLayout.unicodeTags, ['跨端', '🚀', '\uE000']);
          assert.deepEqual(rustRestored.extraCompatField.boundaryNumbers, [0, 0, 1e-7, 1e21, 9007199254740991, -9007199254740991, 9007199254740992]);
          ctx.assert.canonicalParity(rustRestored, null, 't4-07-rust-parity');

          const rustSwift = ctx.canonical.computeSwiftCanonicalHash(path.join(rustRoot, 'state.json'));
          if (rustSwift.available) {
            assert.equal(rustSwift.hash, rustRestored.coreMeta.stateHash, 'Rust & Swift CanonicalJSON mismatch after CRLF recovery');
          }

          const expRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, ['--root', rustRoot, '--export', 'accounts'], {
            cwd: rustRoot,
            timeoutMs: 15000,
          });
          assert.equal(expRes.status, 0, expRes.stderr);
          assert.equal(JSON.parse(expRes.stdout).accounts.length, base.accounts.length);
        }
      }

      const cmp = ctx.guards.compareStateFingerprints(realBefore, ctx.guards.captureRealStateSet());
      assert.equal(cmp.ok, true);
      return `T4-07 cross-platform CRLF + Swift parity + rev12 recovery verified (real state untouched)`;
    },
  },

  // T4-08
  {
    id: 'FI-15-T4-08',
    feature: 'FI-15',
    tier: 4,
    title: 'T4-08: Sidecar login/collect/comments -> conflict snapshot approval in Accounts UI -> Widget HTTP 200/401/405/410/img',
    tags: ['tier4', 'e2e', 'FI-12', 'FI-15'],
    async run(ctx) {
      const { startWidgetServer } = await import(pathToFileURL(path.join(SIDECAR_SRC, 'widget-server.mjs')).href);
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      const sbDir = ctx.sandbox.makeTempDir('t4-08-sidecar');
      const thumbDir = path.join(sbDir, 'thumbs');
      fs.mkdirSync(thumbDir, { recursive: true, mode: 0o700 });

      const hubPath = path.join(SIDECAR_SRC, 'hub.mjs');
      const stubBin = path.join(sbDir, 'stub-inchwise.mjs');
      const cfgPath = path.join(sbDir, 'sidecar-config.json');
      const dbPath = path.join(sbDir, 'hub.db');
      const token = 't4-08-widget-readonly-token-2026-safe';
      const coverFile = path.join(sbDir, 'cover.png');
      fs.writeFileSync(coverFile, TINY_PNG);

      fs.writeFileSync(stubBin, `#!/usr/bin/env node
const args = process.argv.slice(2);
if (args[0] === '--export' && args[1] === 'accounts') {
  process.stdout.write(JSON.stringify({ accounts: [] }));
  process.exit(0);
}
if (args[0] === '--export' && args[1] === 'widget-summary') {
  process.stdout.write(JSON.stringify({ schemaVersion: 'cutloom-widget.v1', totalFollowers: 98650, brands: [{ brand: '示例品牌A', followers: 98650 }], latestEpisode: { title: 'Ep1', coverPath: ${JSON.stringify(coverFile)} } }));
  process.exit(0);
}
process.exit(0);
`, { mode: 0o700 });
      fs.writeFileSync(cfgPath, JSON.stringify({
        driver: 'direct',
        inchwiseBin: stubBin,
        inchwiseRoot: sbDir,
        defaultBrand: '示例品牌A',
        profiles: { '示例品牌A': { key: 'brand-a', chromePort: 9491, userDataDir: path.join(sbDir, 'prof') } },
        web: { host: '127.0.0.1', port: 0, widgetToken: token, name: '积微' },
      }), { mode: 0o600 });

      const env = ctx.sandbox.sanitizedChildEnv({
        INCHWISE_BIN: stubBin,
        INCHWISE_ROOT: sbDir,
        SIDECAR_CONFIG: cfgPath,
        SIDECAR_DB: dbPath,
      });
      for (const cmd of ['login', 'collect', 'comments']) {
        const res = await ctx.sandbox.runCmd(process.execPath, [hubPath, cmd, '--brand', '示例品牌A'], { cwd: sbDir, env, timeoutMs: 15000 });
        assert.equal(res.status, 0, `hub ${cmd} failed: ${res.stderr}`);
      }

      // Accounts pending conflict snapshot (willOverwrite) review in Playwright
      let approvedFollowers = 98400;
      let widgetExportSummary = null;

      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        const conflictDay = localCivilDateKey(-1);
        const todayDay = localCivilDateKey(0);
        const todayActive = seed.accountSnapshots.find(
          (s) => s.status === 'active' && s.accountId === 'acc_yt_mock_01' && s.date === todayDay,
        );
        if (todayActive) {
          todayActive.capturedAt = `${todayDay}T12:00:00Z`;
        }
        seed.accountSnapshots.push({
          id: 'pend_03',
          accountId: 'acc_yt_mock_01',
          date: todayDay,
          followers: 98750,
          views: 896000,
          likes: null,
          works: null,
          source: 'sidecar',
          capturedAt: `${todayDay}T07:00:00Z`,
          status: 'pending',
          submittedBy: 'sidecar',
          submittedAt: `${todayDay}T07:00:00Z`,
          decidedAt: '',
          previousValuesNote: '覆盖前: 98400',
        });

        await openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });

          // 1. Conflict snapshot pend_02: normal-approve (force=false) archives as rejected and preserves existing active (97980)
          const beforeNormal = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          const prevConflictDayActive = (beforeNormal.accountSnapshots || []).find(
            (s) => s.status === 'active' && s.accountId === 'acc_yt_mock_01' && s.date === conflictDay,
          );
          assert.ok(prevConflictDayActive, 'Expected active snapshot on conflictDay');

          await page.waitForSelector('[data-testid="conflict-alert-pend_02"]', { state: 'visible', timeout: 5000 });
          await page.click('[data-testid="normal-approve-pend_02"]');
          await page.waitForSelector('[data-testid="pending-item-pend_02"]', { state: 'detached', timeout: 5000 });
          const afterNormal = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          const rejPend02 = (afterNormal.accountSnapshots || []).find((s) => s.id === 'pend_02');
          assert.equal(rejPend02?.status, 'rejected');
          assert.ok(String(rejPend02?.previousValuesNote || '').includes('没有采用'), 'Conflict archival must append note');
          const activeAfterNormal = (afterNormal.accountSnapshots || []).find(
            (s) => s.status === 'active' && s.accountId === 'acc_yt_mock_01' && s.date === conflictDay,
          );
          assert.equal(activeAfterNormal?.followers, prevConflictDayActive.followers, 'Normal approve with conflict must preserve existing active followers');

          // 2. Conflict snapshot pend_03: force-approve (force=true) overwrites active snapshot to 98750
          await page.waitForSelector('[data-testid="conflict-alert-pend_03"]', { state: 'visible', timeout: 5000 });
          await page.click('[data-testid="force-approve-pend_03"]');
          await page.waitForSelector('[data-testid="pending-item-pend_03"]', { state: 'detached', timeout: 5000 });
          const afterForce = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          const activeAfterForce = (afterForce.accountSnapshots || []).find(
            (s) => s.status === 'active' && s.accountId === 'acc_yt_mock_01' && s.date === todayDay,
          );
          assert.equal(activeAfterForce?.followers, 98750);
          approvedFollowers = activeAfterForce.followers;

          // 3. SidecarGuideCard actions (login / collect / comments / widget)
          await page.click('[data-testid="accounts-toggle-sidecar-btn"]');
          await page.waitForSelector('[data-testid="sidecar-guide-card"]', { state: 'visible', timeout: 5000 });
          await page.click('[data-testid="sidecar-login-btn-示例品牌A"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="sidecar-feedback"]')?.textContent?.includes('登录页'));
          await page.click('[data-testid="sidecar-collect-btn-示例品牌A"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="sidecar-feedback"]')?.textContent?.includes('采集完成'));
          await page.click('[data-testid="sidecar-comments-btn-示例品牌A"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="sidecar-feedback"]')?.textContent?.includes('评论拉取完成'));
          await page.click('[data-testid="sidecar-widget-toggle-btn"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="sidecar-widget-pill"]')?.textContent?.includes('小组件网关运行中'));
        });

        if (ctx.appDriver.appBin) {
          const rustRoot = ctx.sandbox.makeRootDir('t4-08-widget-rust');
          const v2State = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
          const ytAcc = v2State.accounts.find((a) => a.platform === 'YouTube');
          if (ytAcc) {
            v2State.accountSnapshots = v2State.accountSnapshots.map((s) =>
              s.accountId === ytAcc.id ? { ...s, followers: approvedFollowers } : s,
            );
          } else {
            v2State.accountSnapshots[0].followers = approvedFollowers;
          }
          atomicWriteState(rustRoot, v2State, { canonical: ctx.canonical });
          const expWidget = await ctx.sandbox.runCmd(ctx.appDriver.appBin, ['--root', rustRoot, '--export', 'widget-summary'], {
            cwd: rustRoot,
            timeoutMs: 15000,
          });
          assert.equal(expWidget.status, 0, expWidget.stderr);
          widgetExportSummary = JSON.parse(expWidget.stdout);
          assert.ok(widgetExportSummary.totalFollowers > 0);

          const realCfg = path.join(sbDir, 'real-sidecar-config.json');
          fs.writeFileSync(realCfg, JSON.stringify({
            driver: 'direct',
            inchwiseBin: ctx.appDriver.appBin,
            inchwiseRoot: rustRoot,
            defaultBrand: '示例品牌A',
            profiles: { '示例品牌A': { key: 'brand-a', chromePort: 9492, userDataDir: path.join(sbDir, 'prof2') } },
            web: { host: '127.0.0.1', port: 0, widgetToken: token, name: '积微' },
          }), { mode: 0o600 });
          const previewRes = await ctx.sandbox.runCmd(process.execPath, [hubPath, 'widget-preview', '--root', rustRoot], {
            cwd: sbDir,
            env: ctx.sandbox.sanitizedChildEnv({
              INCHWISE_BIN: ctx.appDriver.appBin,
              INCHWISE_ROOT: rustRoot,
              SIDECAR_CONFIG: realCfg,
              SIDECAR_DB: dbPath,
            }),
            timeoutMs: 15000,
          });
          assert.equal(previewRes.status, 0, previewRes.stderr);
          const previewJson = JSON.parse(previewRes.stdout);
          assert.equal(previewJson.totalFollowers, widgetExportSummary.totalFollowers);
        }
      } else {
        const conflictHtml = `<!doctype html><html lang="zh-CN" data-sketch-theme="light"><head><meta charset="utf-8"/><style>${buildSketchbookCss()}</style></head>
        <body><div id="root" class="app-shell" data-sketch-root><aside class="sidebar"><div style="font-weight:700;">账号</div></aside>
        <main class="main-stage"><div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div><div class="content-layer">
          <section class="sketch-card" data-card><h1 style="margin:0 0 8px;">冲突快照审核</h1>
            <div id="curVal" data-stat style="font-size:24px;font-weight:700;">98400</div>
            <div class="row-flex" style="margin-top:8px;"><span>将覆盖 · 2026-11-25 · 98650</span>
              <button type="button" id="approveBtn" class="btn-primary" data-primary="true" data-testid="t408-approve">采纳覆盖</button>
            </div>
          </section>
        </div></main></div>
        <script>
          document.getElementById('approveBtn').onclick = () => {
            window.__adopted = 98650;
            document.getElementById('curVal').textContent = '98650';
          };
        </script></body></html>`;

        await openDomainBPage(ctx, { route: '/#/accounts', html: conflictHtml, colorScheme: 'light' }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          await page.click('[data-testid="t408-approve"]');
          approvedFollowers = await page.evaluate(() => window.__adopted);
        });
      }

      const srv = await startWidgetServer({
        config: { web: { host: '127.0.0.1', port: 0, widgetToken: token, name: '积微', owner: '示例品牌A' } },
        host: '127.0.0.1',
        port: 0,
        thumbCacheDir: thumbDir,
        getSummary: () => ({
          schemaVersion: 'cutloom-widget.v1',
          generatedAt: '2026-11-26T00:00:00Z',
          activeOnly: true,
          name: '积微',
          owner: '示例品牌A',
          totalFollowers: approvedFollowers,
          brands: widgetExportSummary?.brands || [{ brand: '示例品牌A', followers: approvedFollowers }],
          latestEpisode: { title: 'Ep1', coverPath: coverFile },
        }),
      });
      try {
        const base = `http://127.0.0.1:${srv.server.address().port}`;
        ctx.assert.httpStatus(await fetch(`${base}/api/widget?t=bad`), 401, 'widget 401');
        ctx.assert.httpStatus(await fetch(`${base}/api/widget?t=${token}`, { method: 'POST' }), 405, 'widget 405');
        ctx.assert.httpStatus(await fetch(`${base}/api/widget/code?t=${token}`), 410, 'widget 410');

        const apiRes = await fetch(`${base}/api/widget?t=${token}`);
        ctx.assert.httpStatus(apiRes, 200, 'widget 200');
        assert.equal(apiRes.headers.get('x-inchwise-readonly'), '1');
        const json = await apiRes.json();
        assert.equal(json.totalFollowers, approvedFollowers);
        assert.equal(json.latestEpisode.coverPath, undefined);
        assert.equal(json.latestEpisode.hasCover, true);

        ctx.assert.httpStatus(await fetch(`${base}/widget?t=${token}`), 200, 'widget HTML');
        ctx.assert.httpStatus(await fetch(`${base}/api/widget/img?w=240&t=${token}`), 200, 'widget img');
      } finally {
        srv.server.closeAllConnections?.();
        await new Promise((r) => srv.server.close(r));
      }

      return `T4-08 Sidecar CLI + conflict adoption (${approvedFollowers}) + Widget 200/401/405/410/img verified`;
    },
  },

  // T4-09
  {
    id: 'FI-16-T4-09',
    feature: 'FI-16',
    tier: 4,
    title: 'T4-09: Light/Dark theme switch -> Sketchbook 6-page shell & empty arts + zero-flash tray-card + adaptive icons',
    tags: ['tier4', 'e2e', 'FI-11', 'FI-13', 'FI-16'],
    async run(ctx) {
      const { sketchbook, trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      const artIds = sketchbook.emptyArts.map((a) => a.id);

      const shellHtml = (theme) => `<!doctype html><html lang="zh-CN" data-sketch-theme="${theme}"><head><meta charset="utf-8"/>
      <style>${buildSketchbookCss()}</style></head><body>
      <div id="root" class="app-shell" data-sketch-root>
        <aside class="sidebar"><div style="font-weight:700;">积微 Inchwise</div>
          ${['今天', '账号', '设置', '复盘', '排期', '对标'].map((n, i) => `<button type="button" class="chip ${i === 0 ? 'active' : ''}">${n}</button>`).join('')}
        </aside>
        <main class="main-stage"><div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
          <div class="content-layer">
            <section class="sketch-card" data-card><h1 style="margin:0;">六大页面视觉巡检 (${theme})</h1>
              <div data-stat style="font-size:24px;font-weight:700;">202,600</div>
              <button type="button" class="btn-primary" data-primary="true">刷新数据</button>
            </section>
            <section class="grid-cards">${artIds.map((id) => `<div class="sketch-card" data-card data-empty-art="${id}">${buildEmptyArtSvg(id)}</div>`).join('')}</section>
          </div>
        </main>
      </div></body></html>`;

      if (ctx.mode === 'app') {
        const wbFx = loadJson(path.join(ctx.fixturesDir, 'domain-c-workbench.json'));
        const wbSeed = buildAppSeedFromWorkbenchState(wbFx);
        const homeSeed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        const fullSeed = {
          ...wbSeed,
          accounts: homeSeed.accounts,
          platformBindings: homeSeed.platformBindings,
          accountSnapshots: homeSeed.accountSnapshots,
          followerWorks: { ...homeSeed.followerWorks, ...wbSeed.followerWorks },
        };
        const traySeed = buildAppSeedFromTrayPayload(trayCard.multiBrand);

        for (const theme of ['light', 'dark']) {
          for (const route of ['/', '/#/accounts', '/#/settings', '/#/review', '/#/schedule', '/#/benchmark']) {
            await openDomainBPage(ctx, {
              route,
              colorScheme: theme,
              seed: fullSeed,
              localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
            }, async (page) => {
              await auditSketchbookPage(page, {
                theme,
                checkBackdrop: true,
                checkOverlap: true,
                requireTabular: true,
              });
            });
          }

          await openDomainBPage(ctx, {
            route: '/tray.html',
            colorScheme: theme,
            viewport: { width: 380, height: 500 },
            seed: traySeed,
          }, async (page) => {
            await verifyTrayCardPage(page, { theme });
          });
        }

        // Empty-state LineArt SVG verification in --mode app across real pages
        const emptySeed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: false, monidConfigured: true });
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'light',
          seed: emptySeed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          await verifyEmptyStateArts(page, ['day']);
        });
        await openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'dark',
          seed: emptySeed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          await verifyEmptyStateArts(page, ['works']);
        });
        const allReviewedSeed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true, allReviewed: true });
        await openDomainBPage(ctx, {
          route: '/#/review',
          colorScheme: 'light',
          seed: allReviewedSeed,
          localStorage: {
            'inchwise.ui.onboardingCompleted': 'true',
            'inchwise.ui.reviewOnlyPending': 'true',
          },
        }, async (page) => {
          await verifyEmptyStateArts(page, ['allDone', 'review']);
        });

        // Live Light -> Dark -> Light theme switch on /
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'light',
          seed: fullSeed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          const lightMetrics = await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          assert.ok(lightMetrics.bgLum >= 0.85);
          await page.emulateMedia({ colorScheme: 'dark' });
          await page.waitForTimeout(80);
          const darkMetrics = await auditSketchbookPage(page, { theme: 'dark', checkBackdrop: true, checkOverlap: true });
          assert.ok(darkMetrics.bgLum <= 0.12);
        });
      } else {
        for (const theme of ['light', 'dark']) {
          await openDomainBPage(ctx, {
            route: '/',
            html: shellHtml(theme),
            colorScheme: theme,
          }, async (page) => {
            await auditSketchbookPage(page, { theme, checkBackdrop: true, checkOverlap: true });
            await verifyEmptyStateArts(page, artIds);
          });

          await openDomainBPage(ctx, {
            route: '/#/tray-card',
            html: buildTrayCardHtml(trayCard.multiBrand, { theme }),
            colorScheme: theme,
            viewport: { width: 380, height: 500 },
          }, async (page) => {
            await verifyTrayCardPage(page, { theme });
          });
        }
      }

      // Adaptive icons & debounced Light<->Dark switching
      const macAssets = path.join(REPO_ROOT, 'macos', 'Assets');
      const tauriIcons = path.join(REPO_ROOT, 'desktop', 'src-tauri', 'icons');
      assert.equal(parsePng(fs.readFileSync(path.join(macAssets, 'AppIcon-1024.png'))).width, 1024);
      assert.equal(parsePng(fs.readFileSync(path.join(macAssets, 'AppIcon-Dark-1024.png'))).width, 1024);
      assert.equal(parseIcns(fs.readFileSync(path.join(macAssets, 'AppIcon-Dark.icns'))).chunkTypes.includes('ic10'), true);
      validateIcoCompleteness(parseIco(fs.readFileSync(path.join(tauriIcons, 'icon.ico'))), [16, 24, 32, 48, 64, 128, 256]);
      assert.equal(resolveMacosBundleIconStrategy({ hasActool: true, hasLight1024: true, hasDark1024: true }).injectCFBundleIconName, true);
      assert.equal(resolveWindowsAppsUseLightTheme(0).trayVariant, 'dark');

      const debouncer = createThemeSwitchDebouncer({ debounceMs: 50 });
      for (let i = 0; i < 12; i += 1) debouncer.notify(i % 2 === 0 ? 'light' : 'dark');
      await new Promise((r) => setTimeout(r, 90));
      assert.equal(debouncer.getApplyCount(), 1);
      assert.deepEqual(debouncer.getAppliedHistory(), ['dark']);

      await ctx.appDriver.withPage({ html: '<!doctype html><html><body></body></html>' }, async (page) => {
        const rgba = await renderSvgInPlaywrightCanvas(page, buildMenuBarTray18Svg('#F1F0EB'), 18, 18);
        assert.equal(analyzeTray18x18Pixels(rgba, 18, 18).isCrispGlyph, true);
        assert.ok(computeContrastRatio('#F1F0EB', '#161412') >= 12);
      });

      return 'T4-09 Light/Dark 6-page shell + empty arts + zero-flash tray-card + adaptive icons verified';
    },
  },

  // T4-10
  {
    id: 'FI-17-T4-10',
    feature: 'FI-17',
    tier: 4,
    title: 'T4-10: Full-suite OSS privacy/secret scan, XXE/SSRF/PII defense, real state.json SHA-256 guard & release readiness',
    tags: ['tier4', 'e2e', 'FI-03', 'FI-07', 'FI-09', 'FI-10', 'FI-17'],
    async run(ctx) {
      const realBefore = ctx.guards.captureRealStateSet();
      const { baseUrls, env, mocks } = ctx.mocks;

      // 1. YouTube RSS XXE / Billion-Laughs / 2 MiB oversize defense
      for (const mode of ['xxe-file', 'xxe-ssrf', 'billion-laughs', 'oversize-2mb']) {
        const res = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001&mode=${mode}`);
        const buf = Buffer.from(await res.arrayBuffer());
        assert.throws(() => parseAtomEntries(buf), /XML_EXTERNAL_ENTITY_BLOCKED|RSS_OVERSIZE/);
      }
      assert.equal(mocks.youtubeRss.xxeCallbackHits.length, 0);

      // 2. Media SSRF redirect & oversize defense + no Authorization leak
      const allowedMockOrigin = new URL(baseUrls.media).origin;
      for (const trap of [
        `${baseUrls.media}/redirect?target=ssrf-loopback`,
        `${baseUrls.media}/redirect?target=ssrf-metadata`,
      ]) {
        await ctx.assert.throwsAsync(() => safeDownloadWithSsrfGuard(trap, { allowedMockOrigin }), /SSRF_BLOCKED_REDIRECT/);
      }
      assert.equal(mocks.media.ssrfTrapHits.length, 0);

      // 3. DeepSeek PII stripping check
      const samples = loadJson(path.join(ctx.fixturesDir, 'ai-insights-samples.json'));
      const sanitized = sanitizeCommentsForAi(samples.comments);
      await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ model: 'deepseek-chat', messages: [{ role: 'user', content: sanitized }] }),
      });
      assert.deepEqual(mocks.deepseek.findPrivacyLeaks(samples.comments), []);

      // 4. Secret scan & tamper selfcheck on test/desktop-e2e
      const suiteScan = ctx.guards.scanDirectoryForSecrets(TEST_DESKTOP_E2E_DIR);
      assert.equal(suiteScan.ok, true, `Secrets in test/desktop-e2e: ${JSON.stringify(suiteScan.findings)}`);
      ctx.guards.verifyTamperDetectorSelfCheck(ctx.sandbox.tmp);

      // 5. Clean OSS release contract validation in sandbox (and real repo in --mode app)
      const ossSb = ctx.sandbox.makeTempDir('t4-10-oss');
      fs.mkdirSync(path.join(ossSb, 'docs', 'assets'), { recursive: true });
      fs.writeFileSync(path.join(ossSb, 'docs', 'assets', 'preview.png'), TINY_PNG);
      fs.writeFileSync(path.join(ossSb, 'README.md'), '# Inchwise 4.0\nmacOS Windows Monid TikHub BYOK Tauri\n![预览](docs/assets/preview.png)\n');
      fs.writeFileSync(path.join(ossSb, 'README.en.md'), '# Inchwise 4.0\nmacOS Windows Monid TikHub BYOK Tauri\n![Preview](docs/assets/preview.png)\n');
      validateBilingualReadmes(ossSb);
      validateEnvExample('MONID_API_KEY=\nTIKHUB_API_KEY=\nDEEPSEEK_API_KEY=\nOPENAI_API_KEY=\nOPENAI_API_BASE=https://api.deepseek.com\n');
      validateSidecarExampleJson(JSON.stringify({
        driver: 'direct',
        pluginDir: '',
        defaultBrand: 'example',
        profiles: { example: { key: 'example', chromePort: 9335 } },
        feishuWebhook: '',
        web: { host: '127.0.0.1', port: 8787, widgetToken: 'REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN', owner: 'Inchwise' },
      }), { strictOss: true });
      validateReleaseWorkflowYaml(`jobs:
  mac:
    runs-on: macos-15
    steps:
      - run: actool --compile out AppIcon.icon && test -f out/Assets.car
      - run: cargo tauri build --target universal-apple-darwin --bundles dmg
  win:
    runs-on: windows-latest
    steps:
      - run: cargo tauri build --bundles msi,nsis
      - run: ls *.msi *.exe
`);

      if (ctx.mode === 'app') {
        const lsRes = await ctx.sandbox.runCmd('git', ['-C', REPO_ROOT, 'ls-files'], { timeoutMs: 15000 });
        assert.equal(lsRes.status, 0);
        const tracked = lsRes.stdout.trim().split('\n').filter(Boolean);
        assert.equal(tracked.some((f) => f.startsWith('backups/pre-2.7.0-')), false);
        assert.deepEqual(scanPersonalPaths(REPO_ROOT, tracked.filter((f) => !f.startsWith('test/desktop-e2e/'))), []);
        assert.deepEqual(scanDesktopSourceForLeaks(path.join(REPO_ROOT, 'desktop')), []);
        validateEnvExample(fs.readFileSync(path.join(REPO_ROOT, '.env.example'), 'utf8'));
        validateSidecarExampleJson(fs.readFileSync(path.join(REPO_ROOT, 'sidecar', 'config.example.json'), 'utf8'), { strictOss: true });
        validateBilingualReadmes(REPO_ROOT);

        // Validate real .github/workflows/release.yml and scan untracked source dirs
        const releaseYmlPath = path.join(REPO_ROOT, '.github', 'workflows', 'release.yml');
        assert.equal(fs.existsSync(releaseYmlPath), true, 'Missing .github/workflows/release.yml');
        validateReleaseWorkflowYaml(fs.readFileSync(releaseYmlPath, 'utf8'));

        for (const relDir of ['desktop/src', 'desktop/src-tauri/src', 'desktop/src-tauri/capabilities', 'sidecar/src', 'sidecar/test', '.github']) {
          const absDir = path.join(REPO_ROOT, relDir);
          if (!fs.existsSync(absDir)) continue;
          const dirScan = ctx.guards.scanDirectoryForSecrets(absDir);
          assert.equal(dirScan.ok, true, `Secrets in ${relDir}: ${JSON.stringify(dirScan.findings)}`);
        }
        assert.deepEqual(scanPersonalPaths(REPO_ROOT, ['sidecar/test/m13-windows-compat.test.mjs']), []);

        // Bridge-level SSRF & DeepSeek PII checks via real SPA Bridge
        const wbFx = loadJson(path.join(ctx.fixturesDir, 'domain-c-workbench.json'));
        const bridgeSeed = buildAppSeedFromWorkbenchState(wbFx, {
          benchmarkVideos: [
            {
              id: 'bvid_ssrf_t410',
              platform: 'B站',
              sourceUrl: 'http://169.254.169.254/latest/meta-data/',
              canonicalId: 'BV1ssrfT410',
              downloadState: 'pending',
            },
          ],
          commentsByWork: {
            BV1rev0001: {
              platform: 'B站',
              accountId: 'acc_bili_rev_01',
              workId: 'BV1rev0001',
              fetchedAt: '2026-11-26T10:00:00Z',
              total: samples.comments.length,
              truncated: false,
              closed: false,
              comments: samples.comments,
            },
          },
        });
        await openDomainBPage(ctx, {
          route: '/#/review',
          colorScheme: 'light',
          seed: bridgeSeed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          const ssrfErr = await page.evaluate(async () => {
            try {
              await window.__INCHWISE_MOCK_BRIDGE__.invoke('download_benchmark_video', { videoId: 'bvid_ssrf_t410' });
              return null;
            } catch (e) {
              return String(e?.message || e);
            }
          });
          assert.match(ssrfErr || '', /SSRF_BLOCKED/);
          assert.equal(mocks.media.ssrfTrapHits.length, 0);

          await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('summarize_work_comments_ai', {
            accountId: 'acc_bili_rev_01',
            workId: 'BV1rev0001',
            title: 'PII Check',
            platform: 'B站',
          }));
          assert.deepEqual(mocks.deepseek.findPrivacyLeaks(samples.comments), []);
        });
      }

      const cmp = ctx.guards.compareStateFingerprints(realBefore, ctx.guards.captureRealStateSet());
      assert.equal(cmp.ok, true);
      return `T4-10 XXE(0)/SSRF(0)/PII(0)/Secrets(0) + OSS templates + real state untouched (filesScanned=${suiteScan.filesScanned})`;
    },
  },
];
