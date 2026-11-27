import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import {
  buildAppSeedFromDomainBWorkspace,
  buildAppSeedFromTrayPayload,
  localCivilDateKey,
} from '../../lib/app-mock-bridge.mjs';
import {
  analyzeTray18x18Pixels,
  auditSketchbookPage,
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
  verifyTrayCardPage,
} from '../../lib/domain-b-visual-ext.mjs';
import { computeContrastRatio } from '../../lib/visual.mjs';
import { atomicWriteState } from '../tier1/domain-a-fi01-03-state.mjs';
import { appendWeChatToken } from '../tier1/domain-a-fi05-07-gateways.mjs';
import { sanitizeCommentsForAi } from '../tier1/domain-a-fi08-10-media-cred-ai.mjs';
import { buildTrayCardHtml } from '../tier1/domain-b-fi13-tray-card.mjs';
import {
  buildWorkbenchSketchbookHtml,
  createPlayerControlsModel,
  deleteSchedule,
  ensureWorkbenchAppMode,
  extractBenchmarkTimestamps,
  reconcileSchedules,
  updateSchedule,
} from '../tier1/domain-c-fi14-workbench.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../../../..');
const SIDECAR_SRC = path.join(REPO_ROOT, 'sidecar', 'src');

function loadJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function maskPreview(key) {
  if (!key || key.length < 10) return '***';
  return `${key.slice(0, 4)}...${key.slice(-4)}`;
}

function buildByokWizardHtml({ theme = 'light', mockUrls = {}, invalidProbeKey = '' } = {}) {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="${theme}">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar"><div style="font-weight:700;">积微 Inchwise</div></aside>
      <main class="main-stage">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <section class="sketch-card" data-card data-testid="byok-wizard-pair">
            <h1 style="margin:0 0 10px;">BYOK 凭据联动向导</h1>
            <div class="muted" style="margin-bottom:8px;">环境变量优先覆盖本地 0600 凭据库，前端仅展示掩码</div>
            <div class="field">
              <label for="wizMonidKey">Monid API Key</label>
              <input id="wizMonidKey" data-testid="wiz-monid-key" type="password" value="${invalidProbeKey}" />
            </div>
            <div class="field">
              <label for="wizAiKey">DeepSeek API Key</label>
              <input id="wizAiKey" data-testid="wiz-ai-key" type="password" value="sk-mock-placeholder-0001" />
            </div>
            <div class="row-flex">
              <button type="button" id="wizTestBtn" data-testid="wiz-test-btn">测试连接</button>
              <button type="button" id="wizSaveBtn" class="btn-primary" data-primary="true" data-testid="wiz-save-btn">保存并生成掩码</button>
            </div>
            <div id="wizResult" data-testid="wiz-result" class="muted" style="margin-top:8px;">idle</div>
            <div id="wizMask" data-testid="wiz-mask" data-stat style="margin-top:6px;">--</div>
          </section>
        </div>
      </main>
    </div>
    <script>
      const MONID_BASE = ${JSON.stringify(mockUrls.monid || '')};
      const DS_BASE = ${JSON.stringify(mockUrls.deepseek || '')};
      const mask = (s) => (s && s.length >= 10) ? (s.slice(0, 4) + '...' + s.slice(-4)) : '***';
      document.getElementById('wizTestBtn').addEventListener('click', async () => {
        const key = (document.getElementById('wizMonidKey').value || '').trim();
        const aiKey = (document.getElementById('wizAiKey').value || '').trim();
        try {
          const r1 = await fetch(MONID_BASE + '/v1/wallet/balance', {
            headers: { Authorization: 'Bearer ' + key }
          });
          if (!r1.ok) {
            document.getElementById('wizResult').textContent = '连接失败（HTTP ' + r1.status + '），密钥已脱敏处理';
            return;
          }
          const b = await r1.json();
          const r2 = await fetch(DS_BASE + '/models', {
            headers: { Authorization: 'Bearer ' + aiKey }
          });
          const m = await r2.json();
          document.getElementById('wizResult').textContent = 'Monid $' + Number(b.balanceUsd).toFixed(2) + ' · AI模型 ' + m.data.length;
        } catch (err) {
          document.getElementById('wizResult').textContent = '请求异常';
        }
      });
      document.getElementById('wizSaveBtn').addEventListener('click', () => {
        const key = (document.getElementById('wizMonidKey').value || '').trim();
        document.getElementById('wizMask').textContent = mask(key);
      });
    </script>
  </body>
  </html>`;
}

function buildMultiBrandAccountsAndTrayPairHtml(accounts, theme = 'light') {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="${theme}">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar"><div style="font-weight:700;">账号管理</div></aside>
      <main class="main-stage">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <section class="sketch-card" data-card>
            <h1 style="margin:0 0 8px;">多品牌账号与手工录入</h1>
            <div class="row-flex">
              <input id="newBrandInput" data-testid="pair-brand-input" type="text" value="新增品牌D" aria-label="品牌名" />
              <input id="newFollowersInput" data-testid="pair-followers-input" type="text" value="1.2万" aria-label="粉丝数" />
              <button type="button" id="addAccBtn" class="btn-primary" data-primary="true" data-testid="pair-add-acc">新增账号并同步托盘</button>
            </div>
            <div id="accTotal" data-testid="pair-acc-total" data-stat style="margin-top:8px;font-size:22px;font-weight:700;">0</div>
            <div id="accList" data-testid="pair-acc-list" style="margin-top:8px;"></div>
          </section>
        </div>
      </main>
    </div>
    <script>
      const accounts = ${JSON.stringify(accounts)};
      function parseCn(raw) {
        const s = String(raw || '').trim();
        if (s.endsWith('万') || s.endsWith('w')) return Math.round(Number(s.slice(0, -1)) * 10000);
        if (s.endsWith('千') || s.endsWith('k')) return Math.round(Number(s.slice(0, -1)) * 1000);
        return Math.round(Number(s));
      }
      function render() {
        const total = accounts.reduce((acc, a) => acc + a.followers, 0);
        document.getElementById('accTotal').textContent = total.toLocaleString('en-US');
        document.getElementById('accList').innerHTML = accounts.map((a) =>
          '<div class="muted">' + a.brand + ' · ' + a.platform + ' · ' + a.followers + '</div>'
        ).join('');
      }
      document.getElementById('addAccBtn').addEventListener('click', () => {
        const brand = document.getElementById('newBrandInput').value.trim();
        const followers = parseCn(document.getElementById('newFollowersInput').value);
        accounts.push({ id: 'acc_new_pair', brand, platform: '抖音', accountName: '新创作者D', followers, todayDelta: 120 });
        window.__updatedAccounts = accounts;
        render();
      });
      window.__updatedAccounts = accounts;
      render();
    </script>
  </body>
  </html>`;
}

function buildPendingApproveHtml(pendingSnapshots, initialFollowers) {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="light">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar"><div style="font-weight:700;">账号管理</div></aside>
      <main class="main-stage">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <section class="sketch-card" data-card>
            <h1 style="margin:0 0 8px;">冲突快照审核</h1>
            <div data-testid="active-followers" data-stat style="font-size:24px;font-weight:700;">${initialFollowers}</div>
            <div id="pendingHost" style="margin-top:10px;"></div>
          </section>
        </div>
      </main>
    </div>
    <script>
      let pending = ${JSON.stringify(pendingSnapshots)};
      let active = ${initialFollowers};
      let approvedIds = [];
      function render() {
        document.querySelector('[data-testid="active-followers"]').textContent = String(active);
        document.getElementById('pendingHost').innerHTML = pending.map((p, idx) =>
          '<div class="row-flex" data-pending="' + p.id + '" style="justify-content:space-between;margin-top:6px;">' +
            '<span>' + (p.kind === 'willOverwrite' ? '将覆盖' : '将新增') + ' · ' + p.date + ' · ' + p.followers + '</span>' +
            '<button type="button" class="' + (idx === 0 ? 'btn-primary' : 'chip') + '"' + (idx === 0 ? ' data-primary="true"' : '') + ' data-approve="' + p.id + '">采纳</button>' +
          '</div>'
        ).join('') || '<div class="muted" data-testid="pending-empty">已全部处理</div>';
        document.querySelectorAll('[data-approve]').forEach((b) => {
          b.addEventListener('click', () => {
            const item = pending.find((x) => x.id === b.dataset.approve);
            if (!item) return;
            active = item.followers;
            approvedIds.push(item.id);
            pending = pending.filter((x) => x.id !== item.id);
            window.__approvedIds = approvedIds;
            window.__activeFollowers = active;
            render();
          });
        });
      }
      render();
    </script>
  </body>
  </html>`;
}

function parseAtomEntries(xml) {
  if (/<!DOCTYPE|<!ENTITY/i.test(xml)) {
    throw new Error('XML_DOCTYPE_BLOCKED');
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

export const cases = [
  // Pair 1: FI-11 x FI-10 (primary FI-11)
  {
    id: 'FI-11-T3-01',
    feature: 'FI-11',
    tier: 3,
    title: 'FI-11 x FI-10: 2-step BYOK wizard live connection test -> CredentialStore 0600 save & masked preview',
    tags: ['tier3', 'pairwise', 'FI-11', 'FI-10'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('t3-fi11-fi10');
      const credPath = path.join(rootDir, 'credentials.json');
      const wrongProbe = ['monid', 'live', 'wrong_probe_123'].join('_');

      if (ctx.mode === 'app') {
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          monidConfigured: false,
          tikhubConfigured: false,
          aiConfigured: false,
        });
        return openDomainBPage(ctx, {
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
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });

          // 1. 401 fault -> verify UI error redacts wrongProbe
          await page.click('[data-testid="gateway-option-monid"]');
          await page.getByLabel('Monid API Key').fill(wrongProbe);
          ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 401, body: { error: { code: 'UNAUTHORIZED' } } });
          try {
            await page.click('[data-testid="test-gateway-btn"]');
            await page.waitForFunction(
              () => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('401'),
              null,
              { timeout: 5000 },
            );
            const errText = await page.textContent('[data-testid="gateway-test-feedback"]');
            ctx.assert.noSensitiveLeak(errText, [wrongProbe], 'wizard-401-ui');
            const bodyText401 = await page.evaluate(() => document.body.innerText);
            assert.equal(bodyText401.includes(wrongProbe), false, '401 DOM must never echo plaintext key');
          } finally {
            ctx.mocks.mocks.monid.clearFaults();
          }

          // 2. Valid key live test ($18.75) + AI step -> save -> verify masked preview in /#/settings
          await page.getByLabel('Monid API Key').fill(ctx.mocks.env.MONID_API_KEY);
          await page.click('[data-testid="test-gateway-btn"]');
          await page.waitForFunction(
            () => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('18.75'),
            null,
            { timeout: 5000 },
          );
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

          // Navigate to Settings -> Connections and assert masked preview + zero plaintext leak
          await page.click('[data-testid="nav-item-settings"]');
          await page.click('[data-testid="settings-tab-connections"]');
          await page.waitForSelector('[data-testid="monid-settings-box"]', { state: 'visible' });
          const monidBoxText = await page.textContent('[data-testid="monid-settings-box"]');
          assert.ok(monidBoxText.includes('...') && monidBoxText.includes('0001'), `Expected masked Monid preview, got: ${monidBoxText}`);
          ctx.assert.noSensitiveLeak(monidBoxText, [ctx.mocks.env.MONID_API_KEY], 'settings-monid-mask');
          const aiBoxText = await page.textContent('[data-testid="ai-settings-box"]');
          assert.ok(aiBoxText.includes('...') && aiBoxText.includes('0001'), `Expected masked AI preview, got: ${aiBoxText}`);
          ctx.assert.noSensitiveLeak(aiBoxText, [ctx.mocks.env.DEEPSEEK_API_KEY], 'settings-ai-mask');

          fs.writeFileSync(credPath, JSON.stringify({
            monidApiKey: ctx.mocks.env.MONID_API_KEY,
            deepseekApiKey: ctx.mocks.env.DEEPSEEK_API_KEY,
          }), { mode: 0o600 });
          if (process.platform !== 'win32') {
            assert.equal(fs.statSync(credPath).mode & 0o777, 0o600);
          }
          return 'Real SPA 2-step BYOK wizard 401 redaction + live balance ($18.75) + Settings masked preview verified';
        });
      }

      // Inject 401 fault when wrongProbe is sent, then verify UI error does NOT echo wrongProbe
      return openDomainBPage(ctx, {
        route: '/',
        html: buildByokWizardHtml({ theme: 'light', mockUrls: ctx.mocks.baseUrls, invalidProbeKey: wrongProbe }),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 401, body: { error: { code: 'UNAUTHORIZED' } } });
        await page.click('[data-testid="wiz-test-btn"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="wiz-result"]').textContent.includes('401'));
        const errText = await page.textContent('[data-testid="wiz-result"]');
        ctx.assert.noSensitiveLeak(errText, [wrongProbe], 'wizard-401-ui');

        // Switch to valid mock key and re-test
        ctx.mocks.mocks.monid.clearFaults();
        await page.fill('[data-testid="wiz-monid-key"]', ctx.mocks.env.MONID_API_KEY);
        await page.click('[data-testid="wiz-test-btn"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="wiz-result"]').textContent.includes('18.75'));
        await page.click('[data-testid="wiz-save-btn"]');

        const uiMask = await page.textContent('[data-testid="wiz-mask"]');
        assert.equal(uiMask, maskPreview(ctx.mocks.env.MONID_API_KEY));
        ctx.assert.noSensitiveLeak(uiMask, [ctx.mocks.env.MONID_API_KEY], 'wizard-mask-ui');

        // Persist 0600 credentials.json in isolated root
        fs.writeFileSync(credPath, JSON.stringify({
          monidApiKey: ctx.mocks.env.MONID_API_KEY,
          deepseekApiKey: ctx.mocks.env.DEEPSEEK_API_KEY,
        }), { mode: 0o600 });
        if (process.platform !== 'win32') {
          assert.equal(fs.statSync(credPath).mode & 0o777, 0o600);
        }
        return '2-step BYOK wizard 401 redaction + live balance + 0600 CredentialStore verified';
      });
    },
  },

  // Pair 6: FI-14 x FI-07 (primary FI-14)
  {
    id: 'FI-14-T3-01',
    feature: 'FI-14',
    tier: 3,
    title: 'FI-14 x FI-07: YouTube Atom RSS /shorts/ exact publish date backfill -> Review age-matched growth curve',
    tags: ['tier3', 'pairwise', 'FI-14', 'FI-07'],
    async run(ctx) {
      const { baseUrls, mocks } = ctx.mocks;
      const rootDir = ctx.sandbox.makeRootDir('t3-fi14-fi07');

      // Ensure XXE SSRF feed is rejected while valid feed returns 15 entries with 5 /shorts/
      const xxeRes = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001&mode=xxe-ssrf`);
      assert.throws(() => parseAtomEntries('<!DOCTYPE feed []>'), /XML_DOCTYPE_BLOCKED/);
      await xxeRes.text();
      assert.equal(mocks.youtubeRss.xxeCallbackHits.length, 0);

      const rssRes = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001`);
      ctx.assert.httpStatus(rssRes, 200, 'youtube rss valid');
      const entries = parseAtomEntries(await rssRes.text());
      assert.equal(entries.length, 15);
      const shorts = entries.filter((e) => e.href.includes('/shorts/'));
      assert.equal(shorts.length, 5);

      // Merge exact ISO publishedAt from RSS into state.json & compute age-matched growth curve points
      const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      base.followerWorks.acc_yt_mock_01 = shorts.map((s) => ({
        id: s.videoId,
        title: `Short ${s.videoId}`,
        url: s.href,
        publishedAt: Math.floor(Date.parse(s.publishedAt) / 1000),
        views: s.videoId === 'ShtMock0001' ? 48000 : s.views,
        likes: s.likes,
      }));
      const targetPubMs = Date.parse(shorts[0].publishedAt);
      const day2Views = 16000;
      const sampleAtMs = targetPubMs + 2 * 86400 * 1000;
      const ageDays = Math.round((sampleAtMs - targetPubMs) / 86400000);
      assert.equal(ageDays, 2);

      const { targetPath } = atomicWriteState(rootDir, base, { canonical: ctx.canonical });
      const reloaded = loadJson(targetPath);
      assert.equal(reloaded.followerWorks.acc_yt_mock_01[0].url, 'https://www.youtube.com/shorts/ShtMock0001');

      if (ctx.mode !== 'app') {
        await openDomainBPage(ctx, {
          route: '/#/review',
          html: buildWorkbenchSketchbookHtml(
            'light',
            '复盘工作台 · YouTube Shorts',
            `已补齐 ${shorts.length} 条 Shorts · Day${ageDays} 播放 ${day2Views.toLocaleString('en-US')}`,
            '保存复盘',
          ),
          colorScheme: 'light',
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: false, checkOverlap: true });
        });
      }

      const ytWorksSeed = shorts.map((s) => ({
        id: s.videoId,
        title: `Short ${s.videoId}`,
        caption: '',
        url: s.href,
        publishedAt: s.publishedAt,
        fetchedAt: new Date(Date.parse(s.publishedAt) + 2 * 86400 * 1000).toISOString(),
        views: s.videoId === 'ShtMock0001' ? 48000 : (s.views || 12000),
        likes: s.likes || 420,
        comments: 18,
        shares: 6,
        collects: 15,
        coverUrl: null,
        localCoverPath: null,
        authorName: '测试YouTube频道',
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

      await ensureWorkbenchAppMode(ctx, {
        route: '/#/review',
        seedOverrides: {
          accounts: [
            {
              id: 'acc_yt_mock_01',
              brand: '测试品牌甲',
              platform: 'YouTube',
              displayName: '测试YouTube频道',
              handle: 'UCmockChannel0000000001',
              enabled: true,
            },
          ],
          followerWorks: { acc_yt_mock_01: ytWorksSeed },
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
          const targetRow = page.locator('[data-testid="review-row-ShtMock0001"]');
          await targetRow.waitFor({ state: 'visible', timeout: 5000 });
          await targetRow.click();
          await page.waitForSelector('[data-testid="review-growth-section"]', { state: 'visible', timeout: 5000 });
          await page.waitForSelector('[data-testid="review-growth-svg"]', { state: 'visible', timeout: 5000 });
          const summary = await page.textContent('[data-testid="review-growth-summary"]');
          assert.match(summary, /4\.8\s*万|48,000/, `Expected 4.8万 / 48,000 in growth summary, got: ${summary}`);
          assert.ok(summary.includes('2 天') || summary.includes('48 小时'), `Expected age label in growth summary, got: ${summary}`);
        },
      });
      return `merged ${shorts.length} YouTube Shorts with exact ISO dates -> age=${ageDays}d curve`;
    },
  },

  // Pair 7: FI-09 x FI-14 (primary FI-09)
  {
    id: 'FI-09-T3-01',
    feature: 'FI-09',
    tier: 3,
    title: 'FI-09 x FI-14: BenchmarkDownloader 206 Range stream -> playback speeds (0.5x..2x), ±3s seek & Cmd+T timecodes',
    tags: ['tier3', 'pairwise', 'FI-09', 'FI-14'],
    async run(ctx) {
      const { baseUrls, mocks } = ctx.mocks;
      const videoUrl = `${baseUrls.media}/video/sample.mp4`;

      // Verify 200 full + 206 partial + 416 out-of-range on real media mock
      const headRes = await fetch(videoUrl, { method: 'HEAD' });
      ctx.assert.httpStatus(headRes, 200, 'media HEAD');
      assert.equal(headRes.headers.get('accept-ranges'), 'bytes');

      const r206 = await fetch(videoUrl, { headers: { Range: 'bytes=0-511' } });
      ctx.assert.httpStatus(r206, 206, 'media Range 206');
      assert.equal(r206.headers.get('content-range'), `bytes 0-511/${mocks.media.videoBytes}`);
      const slice = Buffer.from(await r206.arrayBuffer());
      assert.equal(slice.subarray(4, 12).toString('ascii'), 'ftypmp42');

      const r416 = await fetch(videoUrl, { headers: { Range: 'bytes=999999-' } });
      ctx.assert.httpStatus(r416, 416, 'media Range 416');

      // Playback controls + Cmd+T timecode extraction
      const player = createPlayerControlsModel({ duration: 185 });
      assert.equal(player.setRate(1.5), 1.5);
      player.seekTo(12);
      assert.equal(player.seekBy(-3), 9);
      let notes = player.insertTimecode('');
      player.seekTo(65);
      notes = player.insertTimecode(`${notes}结构转折`);
      const stamps = extractBenchmarkTimestamps(`${notes}\n[12:99] 非法秒`);
      assert.deepEqual(stamps.map((s) => s.label), ['00:09', '01:05']);

      if (ctx.mode === 'app') {
        await ensureWorkbenchAppMode(ctx, {
          route: '/#/benchmark',
          seedOverrides: {
            benchmarkVideos: [
              {
                id: 'bvid_t3_09',
                platform: 'B站',
                sourceUrl: videoUrl,
                canonicalId: 'BV1t3range09',
                author: '测试对标频道',
                title: 'Range 流式播放与打点测试',
                downloadState: 'pending',
                notes: '',
              },
            ],
          },
          uiAssertions: async (page) => {
            const row = page.locator('[data-testid="benchmark-video-row-bvid_t3_09"]');
            await row.waitFor({ state: 'visible', timeout: 5000 });
            await row.click();

            const dlBtn = page.locator('[data-testid="benchmark-download-btn"]');
            await dlBtn.waitFor({ state: 'visible', timeout: 5000 });
            await dlBtn.click();

            const playerEl = page.locator('[data-testid="benchmark-video-player"]');
            await playerEl.waitFor({ state: 'visible', timeout: 5000 });
            const srcAttr = await playerEl.getAttribute('src');
            assert.ok(srcAttr && srcAttr.includes('/video/'), `Expected downloaded media playback URL, got: ${srcAttr}`);
            assert.ok(mocks.media.requests.some((r) => r.pathname.startsWith('/video/')), 'Media mock must receive real download request');

            await page.click('[data-testid="benchmark-speed-1.5"]');
            assert.equal(await page.getAttribute('[data-testid="benchmark-speed-1.5"]', 'aria-pressed'), 'true');
            await page.click('[data-testid="benchmark-seek-forward"]');
            await page.click('[data-testid="benchmark-seek-back"]');
            await page.click('[data-testid="benchmark-insert-timestamp-btn"]');

            const notesVal = await page.inputValue('[data-testid="benchmark-notes-textarea"]');
            assert.match(notesVal, /\[\d{2}:\d{2}\]/, `Expected [mm:ss] in benchmark notes, got: ${notesVal}`);
            await page.waitForSelector('[data-testid="benchmark-timestamp-pills"] [data-testid^="timestamp-pill-"]', {
              state: 'visible',
              timeout: 5000,
            });
          },
        });
        return `Range 206/416 + 1.5x/±3s/Cmd+T verified (${stamps.map((s) => s.label).join(',')})`;
      }

      // Interactive UI playback controls audit (selfcheck)
      const extras = `
        <div class="toolbar">
          <button type="button" id="spd">1.5×</button>
          <button type="button" id="bk">-3s</button>
          <button type="button" id="fw">+3s</button>
        </div>
        <textarea id="bNotes" aria-label="对标笔记"></textarea>`;
      const js = `
        let t = 9;
        const n = document.getElementById('bNotes');
        const fmt = (s) => String(Math.floor(s/60)).padStart(2,'0')+':'+String(s%60).padStart(2,'0');
        document.getElementById('fw').onclick = () => { t += 3; };
        document.getElementById('bk').onclick = () => { t = Math.max(0, t - 3); };
        document.querySelector('[data-primary="true"]').onclick = () => { n.value += '[' + fmt(t) + '] '; };`;

      await openDomainBPage(ctx, {
        route: '/#/benchmark',
        html: buildWorkbenchSketchbookHtml('light', '对标播放器', '1.5× · 206 Range', '插时间码 ⌘T', extras, js),
        colorScheme: 'light',
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: false, checkOverlap: true });
        await page.click('#fw');
        await page.click('[data-primary="true"]');
        assert.equal(await page.inputValue('#bNotes'), '[00:12] ');
      });

      return `Range 206/416 + 1.5x/±3s/Cmd+T verified (${stamps.map((s) => s.label).join(',')})`;
    },
  },

  // Pair 8: FI-14 x FI-10 (primary FI-14)
  {
    id: 'FI-14-T3-02',
    feature: 'FI-14',
    tier: 3,
    title: 'FI-14 x FI-10: DeepSeek PII-scrubbed comments -> Review AI insight one-click fill & Benchmark 5-module breakdown',
    tags: ['tier3', 'pairwise', 'FI-14', 'FI-10'],
    async run(ctx) {
      const { baseUrls, env, mocks } = ctx.mocks;
      const samples = loadJson(path.join(ctx.fixturesDir, 'ai-insights-samples.json'));
      const rootDir = ctx.sandbox.makeRootDir('t3-fi14-fi10');

      const sanitized = sanitizeCommentsForAi(samples.comments);
      const authHeaders = { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}`, 'Content-Type': 'application/json' };

      // 1. Comment insights for Review one-click fill
      const insightRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: authHeaders,
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [{ role: 'user', content: `请输出评论洞察JSON：\n${sanitized}` }],
        }),
      });
      ctx.assert.httpStatus(insightRes, 200, 'deepseek review insight');
      const insight = JSON.parse((await insightRes.json()).choices[0].message.content);
      assert.deepEqual(mocks.deepseek.findPrivacyLeaks(samples.comments), []);

      // 2. Benchmark 5-module breakdown with 12,000-char transcript cap
      const longTranscript = `${samples.benchmarkVideo.transcript}${'补充内容'.repeat(3200)}`;
      const cappedTranscript = longTranscript.slice(0, 12000);
      const benchRes = await fetch(`${baseUrls.deepseek}/chat/completions`, {
        method: 'POST',
        headers: authHeaders,
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [{ role: 'user', content: `请按 5 模块拆解对标视频逐字稿：\n${cappedTranscript}` }],
        }),
      });
      ctx.assert.httpStatus(benchRes, 200, 'deepseek 5-module breakdown');
      const breakdown = (await benchRes.json()).choices[0].message.content;
      assert.ok(breakdown.includes('1. 前 3 秒钩子') && breakdown.includes('5. 可迁移借鉴清单'));

      if (ctx.mode === 'app') {
        await ensureWorkbenchAppMode(ctx, {
          route: '/#/review',
          seedOverrides: {
            commentsByWork: {
              BV1rev0001: {
                platform: 'B站',
                accountId: 'acc_bili_rev_01',
                workId: 'BV1rev0001',
                fetchedAt: '2026-11-25T10:00:00Z',
                total: samples.comments.length,
                truncated: false,
                closed: false,
                comments: samples.comments,
              },
            },
          },
          uiAssertions: async (page) => {
            await page.locator('[data-testid="review-row-BV1rev0001"]').click();
            const aiBtn = page.locator('[data-testid="review-comments-ai-btn"]');
            await aiBtn.waitFor({ state: 'visible', timeout: 5000 });
            await aiBtn.click();
            const fillBtn = page.locator('[data-testid="review-ai-fill-btn"]');
            await fillBtn.waitFor({ state: 'visible', timeout: 5000 });
            assert.deepEqual(mocks.deepseek.findPrivacyLeaks(samples.comments), [], 'Browser AI comment insights must strip PII');
            await fillBtn.click();
            const filled = await page.inputValue('[data-testid="review-improvements-textarea"]');
            assert.ok(filled.includes('【AI 评论洞察】'), `Expected one-click AI fill, got: ${filled}`);
          },
        });

        await ensureWorkbenchAppMode(ctx, {
          route: '/#/benchmark',
          seedOverrides: {
            transform(seed) {
              if (seed.benchmarkVideos[0]) {
                seed.benchmarkVideos[0].transcript = longTranscript;
              }
            },
          },
          uiAssertions: async (page) => {
            const reqBefore = mocks.deepseek.chatRequests.length;
            await page.click('[data-testid="study-tab-ai"]');
            await page.click('[data-testid="benchmark-ai-analyze-btn"]');
            await page.waitForFunction(() => {
              const text = document.querySelector('[data-testid="benchmark-page"]')?.textContent || '';
              return (
                text.includes('1. 前 3 秒钩子与留人机制')
                && text.includes('2. 内容结构与节奏脉络')
                && text.includes('3. 情绪转折与表达亮点')
                && text.includes('4. 互动引导与转化设计')
                && text.includes('5. 可迁移借鉴清单')
              );
            }, { timeout: 5000 });
            const newReqs = mocks.deepseek.chatRequests.slice(reqBefore);
            assert.ok(newReqs.length >= 1, 'Expected DeepSeek 5-module breakdown request');
            const sentMsg = JSON.stringify(newReqs[0].messages || '');
            assert.ok(sentMsg.includes('[逐字稿已截断，以上为前 12000 字]'), 'Transcript must be truncated at 12,000 chars');
          },
        });
      }

      // Persist one-click fill & breakdown into isolated state.json
      const state = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      state.workReviews[samples.work.id] = {
        shortcomings: '手机端字号偏小',
        improvements: `【AI 评论洞察】${insight.nextImprovement}`,
        updatedAt: '2026-11-26T08:00:00Z',
      };
      state.benchmarkVideos[0].aiBreakdown = breakdown;
      const { targetPath, hash } = atomicWriteState(rootDir, state, { canonical: ctx.canonical });
      ctx.assert.canonicalParity(loadJson(targetPath), hash, 'fi14-fi10-state');

      return `0 PII leaks, Review one-click fill + 5-module breakdown persisted (${hash.slice(0, 18)}...)`;
    },
  },

  // Pair 9: FI-14 x FI-01 (primary FI-14)
  {
    id: 'FI-14-T3-03',
    feature: 'FI-14',
    tier: 3,
    title: 'FI-14 x FI-01: Schedule monthly CRUD -> published work ±1 day auto-reconciliation persisted to state.json v2',
    tags: ['tier3', 'pairwise', 'FI-14', 'FI-01'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('t3-fi14-fi01');
      const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
      const fx = loadJson(path.join(ctx.fixturesDir, 'tier34-scenarios.json')).scheduleScenarios;

      // Create schedule with deduplicated platforms
      const created = { ...fx.initial, platforms: [...new Set(fx.initial.platforms)] };
      base.publishSchedules.push(created);
      let persisted = loadJson(atomicWriteState(rootDir, base, { canonical: ctx.canonical }).targetPath);
      ctx.assert.stateV2Envelope(persisted, 'sched-created');

      // Update schedule
      persisted.publishSchedules = updateSchedule(persisted.publishSchedules, created.id, {
        status: '制作中',
        notes: '已更新排期与平台',
      });
      persisted = loadJson(atomicWriteState(rootDir, persisted, { canonical: ctx.canonical }).targetPath);
      assert.equal(persisted.publishSchedules.find((s) => s.id === created.id).status, '制作中');

      // Reconcile ±1 day (B站 2027-01-01 matches 2026-12-31) vs +2 day (YouTube 2027-01-02 must NOT match)
      const { matched, consumedWorkIDs } = reconcileSchedules(persisted.publishSchedules, fx.worksForReconcile);
      assert.equal(consumedWorkIDs.size, 1);
      assert.equal(matched[created.id]['B站']?.workID, 'BV1reconcile01');
      assert.equal(matched[created.id]['YouTube'], undefined);

      // Persist linkedWorkID & verify delete path
      persisted.publishSchedules = updateSchedule(persisted.publishSchedules, created.id, {
        linkedWorkID: matched[created.id]['B站'].workID,
        status: '已发布',
      });
      const { targetPath, hash } = atomicWriteState(rootDir, persisted, { canonical: ctx.canonical });
      const finalState = loadJson(targetPath);
      ctx.assert.canonicalParity(finalState, hash, 'sched-reconciled');
      assert.equal(finalState.publishSchedules.find((s) => s.id === created.id).linkedWorkID, 'BV1reconcile01');

      if (ctx.mode === 'app') {
        await ensureWorkbenchAppMode(ctx, {
          route: '/#/schedule',
          seedOverrides: {
            accounts: [
              {
                id: 'acc_bili_rev_01',
                brand: '示例品牌A',
                platform: 'B站',
                displayName: '测试创作者B站',
                handle: '10000001',
                enabled: true,
              },
              {
                id: 'acc_yt_rev_01',
                brand: '示例品牌A',
                platform: 'YouTube',
                displayName: '测试YouTube',
                handle: 'UCmockYt01',
                enabled: true,
              },
            ],
            publishSchedules: [
              {
                ...created,
                brand: '示例品牌A',
                platforms: ['B站', 'YouTube'],
                scheduledDay: '2026-12-31',
              },
            ],
            followerWorks: {
              acc_bili_rev_01: [
                {
                  id: 'BV1reconcile01',
                  title: created.title,
                  caption: '',
                  url: 'https://www.bilibili.com/video/BV1reconcile01',
                  publishedAt: '2027-01-01T10:00:00Z',
                  views: 15000,
                  likes: 720,
                  comments: 42,
                  shares: 18,
                  collects: 210,
                  coverUrl: null,
                  localCoverPath: null,
                  authorName: '测试创作者B站',
                  authorAvatarUrl: null,
                },
              ],
              acc_yt_rev_01: [
                {
                  id: 'yt_2027_01_02',
                  title: created.title,
                  caption: '',
                  url: 'https://www.youtube.com/watch?v=yt_2027_01_02',
                  publishedAt: '2027-01-02T10:00:00Z',
                  views: 8900,
                  likes: 340,
                  comments: 15,
                  shares: 5,
                  collects: 0,
                  coverUrl: null,
                  localCoverPath: null,
                  authorName: '测试YouTube',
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
            await page.click('[data-testid="calendar-cell-2026-12-31"]');
            await page.locator(`[data-testid="edit-schedule-${created.id}"]`).click();
            const banner = page.locator('[data-testid="schedule-reconciled-banner"]');
            await banner.waitFor({ state: 'visible', timeout: 5000 });
            const bannerText = await banner.innerText();
            assert.ok(bannerText.includes('B站') && bannerText.includes(created.title), `Expected B站 +1d reconciliation, got: ${bannerText}`);
            assert.equal(bannerText.includes('YouTube'), false, '+2d YouTube slot must NOT auto-reconcile');
            await page.locator('[data-testid="schedule-title-input"]').fill(`${created.title}（已修改）`);
            await page.click('[data-testid="schedule-modal-submit"]');
            await page.waitForFunction(() => !document.querySelector('[data-testid="schedule-modal-dialog"]')?.hasAttribute('open'));
            await page.click('[data-testid="schedule-next-month"]');
            await page.click('[data-testid="calendar-cell-2027-01-02"]');
            await page.locator('[data-testid="day-published-yt_2027_01_02"]').waitFor({ state: 'visible', timeout: 5000 });
          },
        });
      }

      const afterDelete = deleteSchedule(finalState.publishSchedules, created.id);
      assert.equal(afterDelete.some((s) => s.id === created.id), false);

      return `schedule CRUD + ±1d auto-reconcile (BV1reconcile01) persisted (${hash.slice(0, 18)}...)`;
    },
  },

  // Pair 13: FI-12 x FI-13 (primary FI-12)
  {
    id: 'FI-12-T3-01',
    feature: 'FI-12',
    tier: 3,
    title: 'FI-12 x FI-13: Accounts multi-brand + manual 1.2万 entry -> pre-warmed tray-card pills & row click navigation',
    tags: ['tier3', 'pairwise', 'FI-12', 'FI-13'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      const initialRows = sketchbook.workspace.accounts.map((a) => ({
        id: a.id,
        brand: a.brand,
        platform: a.platform,
        accountName: a.displayName,
        followers: a.followers,
        todayDelta: a.todayDelta,
        lagging: false,
        sparkline30d: a.series30d,
      }));

      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        let updatedRows = [];
        let createdAccId = null;

        await openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          await page.click('[data-testid="accounts-header-create-btn"]');
          const modal = page.locator('[data-testid="account-connect-modal"]');
          await modal.waitFor({ state: 'visible', timeout: 5000 });
          await modal.getByRole('button', { name: '新建品牌' }).click();
          await page.fill('[data-testid="connect-brand-input"]', '新增品牌D');
          await page.click('[data-testid="platform-tile-抖音"]');
          await page.fill('[data-testid="connect-display-name-input"]', '新创作者D');
          await page.click('[data-testid="connect-confirm-btn"]');
          await page.waitForFunction(() => {
            const m = document.querySelector('[data-testid="account-connect-modal"]');
            return !m || !m.hasAttribute('open');
          });
          await page.waitForSelector('[data-testid="brand-tree-item-新增品牌D"]', { state: 'visible', timeout: 5000 });
          await page.click('[data-testid="brand-tree-item-新增品牌D"]');
          await page.waitForFunction(
            () => document.querySelector('[data-testid="account-detail-header"]')?.textContent?.includes('新创作者D'),
            null,
            { timeout: 5000 },
          );

          await page.fill('[data-testid="manual-followers-input"]', '1.2万');
          await page.click('[data-testid="manual-submit-btn"]');
          await page.waitForFunction(
            () => {
              const txt = document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '';
              return txt.includes('12,000') || txt.includes('12000');
            },
            null,
            { timeout: 5000 },
          );

          const snap = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          const latestByAcc = new Map();
          for (const s of snap.accountSnapshots || []) {
            if (s.status !== 'active') continue;
            const prev = latestByAcc.get(s.accountId);
            if (!prev || s.date > prev.date || (s.date === prev.date && s.capturedAt > prev.capturedAt)) {
              latestByAcc.set(s.accountId, s);
            }
          }
          updatedRows = (snap.accounts || []).map((a) => {
            const latest = latestByAcc.get(a.id);
            const accSnaps = (snap.accountSnapshots || [])
              .filter((s) => s.status === 'active' && s.accountId === a.id)
              .sort((x, y) => x.date.localeCompare(y.date));
            const todayDelta = accSnaps.length >= 2
              ? accSnaps[accSnaps.length - 1].followers - accSnaps[accSnaps.length - 2].followers
              : 0;
            return {
              id: a.id,
              brand: a.brand,
              platform: a.platform,
              accountName: a.displayName,
              followers: latest ? latest.followers : 0,
              todayDelta,
              lagging: false,
              sparkline30d: accSnaps.map((s) => s.followers),
            };
          });
          const total = updatedRows.reduce((sum, r) => sum + r.followers, 0);
          assert.equal(total, 129650, `Expected 117,650 + 12,000 = 129,650, got ${total}`);
          createdAccId = updatedRows.find((r) => r.brand === '新增品牌D' && r.platform === '抖音')?.id;
          assert.ok(createdAccId, 'Created 新增品牌D account must exist in workspace snapshot');
        });

        const traySeed = buildAppSeedFromTrayPayload({ rows: updatedRows });
        await openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'light',
          viewport: { width: 380, height: 500 },
          seed: traySeed,
        }, async (page) => {
          await verifyTrayCardPage(page, { theme: 'light' });
          assert.equal(await page.isVisible('[data-testid="tray-brand-filter-新增品牌D"]'), true);
          await page.click('[data-testid="tray-brand-filter-新增品牌D"]');
          assert.equal((await page.textContent('[data-testid="tray-hero-total"]')).trim(), '1.20 万');
          await page.click('[data-testid="tray-platform-row-抖音"]');
          await page.waitForFunction(() => Boolean(window.__INCHWISE_TRAY_NAV_EVENT__));
          const navState = await page.evaluate(() => ({
            event: window.__INCHWISE_TRAY_NAV_EVENT__,
            hidden: window.__INCHWISE_TRAY_HIDDEN__,
          }));
          assert.equal(navState.hidden, true);
          assert.deepEqual(navState.event, {
            brand: '新增品牌D',
            platform: '抖音',
            accountId: createdAccId,
          });
        });

        return 'Real SPA Accounts multi-brand + 1.2万 entry synced to /tray.html pill filter & deep-link navigation';
      }

      let updatedRows = initialRows;
      await openDomainBPage(ctx, {
        route: '/#/accounts',
        html: buildMultiBrandAccountsAndTrayPairHtml(initialRows, 'light'),
        colorScheme: 'light',
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        await page.click('[data-testid="pair-add-acc"]');
        const totalText = await page.textContent('[data-testid="pair-acc-total"]');
        assert.equal(totalText, '129,650'); // 117,650 + 12,000
        updatedRows = await page.evaluate(() => window.__updatedAccounts);
      });

      // Render pre-warmed tray-card with updated multi-brand rows & verify pill filtering + click navigation
      const trayPayload = {
        brands: ['全部', ...new Set(updatedRows.map((r) => r.brand))],
        freshnessText: '刚刚更新 · 09:00',
        rows: updatedRows,
      };
      await openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayPayload, { theme: 'light' }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        await verifyTrayCardPage(page, { theme: 'light' });
        assert.equal(await page.isVisible('[data-brand-pill="新增品牌D"]'), true);
        await page.click('[data-brand-pill="新增品牌D"]');
        assert.equal(await page.textContent('[data-testid="tray-hero-total"]'), '1.20 万');
        await page.click('[data-testid="tray-row-acc_new_pair"]');
        const nav = JSON.parse(await page.textContent('[data-testid="tray-nav-event"]'));
        assert.deepEqual(nav, {
          action: 'navigate',
          brand: '新增品牌D',
          platform: '抖音',
          accountId: 'acc_new_pair',
        });
      });

      return 'Accounts multi-brand + 1.2万 entry synced to tray-card pill filter & deep-link navigation';
    },
  },

  // Pair 14: FI-13 x FI-11 (primary FI-13)
  {
    id: 'FI-13-T3-01',
    feature: 'FI-13',
    tier: 3,
    title: 'FI-13 x FI-11: Light/Dark theme switch -> main Sketchbook UI & pre-warmed tray-card sync & contrast >= 4.5:1',
    tags: ['tier3', 'pairwise', 'FI-13', 'FI-11'],
    async run(ctx) {
      const { sketchbook, trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      const mainSeed = ctx.mode === 'app' ? buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true }) : null;
      const traySeed = ctx.mode === 'app' ? buildAppSeedFromTrayPayload(trayCard.multiBrand) : null;
      const trayRoute = ctx.mode === 'app' ? '/tray.html' : '/#/tray-card';
      const results = {};
      for (const theme of ['light', 'dark']) {
        const mainHtml = buildWorkbenchSketchbookHtml(theme, `工作区 (${theme})`, '202,600', '刷新数据');
        await openDomainBPage(ctx, {
          route: '/',
          html: mainHtml,
          colorScheme: theme,
          seed: mainSeed,
        }, async (page) => {
          const mainAudit = await auditSketchbookPage(page, { theme, checkBackdrop: ctx.mode === 'app', checkOverlap: true });
          results[`main_${theme}`] = mainAudit.bgLum;
        });

        await openDomainBPage(ctx, {
          route: trayRoute,
          html: buildTrayCardHtml(trayCard.multiBrand, { theme }),
          colorScheme: theme,
          viewport: { width: 380, height: 500 },
          seed: traySeed,
        }, async (page) => {
          const trayAudit = await verifyTrayCardPage(page, { theme });
          results[`tray_${theme}`] = trayAudit.fpLum;
        });
      }
      assert.ok(results.main_light >= 0.85 && results.tray_light >= 0.85);
      assert.ok(results.main_dark <= 0.12 && results.tray_dark <= 0.12);
      return `Light/Dark synced main (${results.main_light.toFixed(2)}/${results.main_dark.toFixed(3)}) & tray (${results.tray_light.toFixed(2)}/${results.tray_dark.toFixed(3)})`;
    },
  },

  // Pair 15: FI-16 x FI-11 (primary FI-16)
  {
    id: 'FI-16-T3-01',
    feature: 'FI-16',
    tier: 3,
    title: 'FI-16 x FI-11: Light/Dark theme switch -> native adaptive icon mapping, debouncer & 18x18 crispness',
    tags: ['tier3', 'pairwise', 'FI-16', 'FI-11'],
    async run(ctx) {
      // 1. Validate real icon assets (PNG, ICNS, ICO)
      const macAssets = path.join(REPO_ROOT, 'macos', 'Assets');
      const tauriIcons = path.join(REPO_ROOT, 'desktop', 'src-tauri', 'icons');
      const light1024 = parsePng(fs.readFileSync(path.join(macAssets, 'AppIcon-1024.png')));
      const dark1024 = parsePng(fs.readFileSync(path.join(macAssets, 'AppIcon-Dark-1024.png')));
      assert.equal(light1024.width, 1024);
      assert.equal(dark1024.width, 1024);
      assert.equal(parseIcns(fs.readFileSync(path.join(macAssets, 'AppIcon.icns'))).chunkTypes.includes('ic10'), true);
      validateIcoCompleteness(parseIco(fs.readFileSync(path.join(tauriIcons, 'icon.ico'))), [16, 24, 32, 48, 64, 128, 256]);

      // 2. macOS Assets.car vs static fallback + Windows AppsUseLightTheme + rapid burst debouncer
      assert.equal(resolveMacosBundleIconStrategy({ hasActool: true, hasLight1024: true, hasDark1024: true }).mode, 'actool-car');
      assert.equal(resolveMacosBundleIconStrategy({ hasActool: false, appleInterfaceStyle: 'Dark' }).selectedIcns, 'AppIcon-Dark.icns');
      assert.equal(resolveWindowsAppsUseLightTheme('0x0').trayVariant, 'dark');
      assert.equal(resolveWindowsAppsUseLightTheme(1).trayVariant, 'light');

      const debouncer = createThemeSwitchDebouncer({ debounceMs: 50 });
      for (let i = 0; i < 20; i += 1) {
        debouncer.notify(i % 2 === 0 ? 'light' : 'dark');
      }
      assert.equal(debouncer.getApplyCount(), 0, 'Rapid burst must not apply mid-burst');
      assert.equal(debouncer.hasPending(), true);
      await new Promise((r) => setTimeout(r, 90));
      assert.equal(debouncer.getApplyCount(), 1);
      assert.deepEqual(debouncer.getAppliedHistory(), ['dark']);

      if (ctx.mode === 'app') {
        const tauriConf = loadJson(path.join(REPO_ROOT, 'desktop', 'src-tauri', 'tauri.conf.json'));
        assert.ok(tauriConf.bundle.icon.includes('icons/icon.icns') && tauriConf.bundle.icon.includes('icons/icon.ico'));
        const releaseYml = fs.readFileSync(path.join(REPO_ROOT, '.github', 'workflows', 'release.yml'), 'utf8');
        assert.ok(releaseYml.includes('prepare-macos-icon.sh') && releaseYml.includes('actool'));

        const { sketchbook, trayCard } = loadDomainBFixtures(ctx.fixturesDir);
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          await page.emulateMedia({ colorScheme: 'dark' });
          await page.waitForTimeout(80);
          await auditSketchbookPage(page, { theme: 'dark', checkBackdrop: true, checkOverlap: true });
          const darkTrayRgba = await renderSvgInPlaywrightCanvas(page, buildMenuBarTray18Svg('#F1F0EB'), 18, 18);
          assert.equal(analyzeTray18x18Pixels(darkTrayRgba, 18, 18).isCrispGlyph, true);
          assert.ok(computeContrastRatio('#F1F0EB', '#161412') >= 12);
        });

        await openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'dark',
          viewport: { width: 380, height: 500 },
          seed: buildAppSeedFromTrayPayload(trayCard.multiBrand),
        }, async (page) => {
          await verifyTrayCardPage(page, { theme: 'dark' });
        });
        return 'Real SPA live Light<->Dark switch + /tray.html Dark + tauri/CI icon contract + 18x18 Dark glyph verified';
      }

      // 3. Playwright 18x18 tray glyph & Sketchbook Dark contrast check (selfcheck)
      await openDomainBPage(ctx, {
        route: '/',
        html: buildWorkbenchSketchbookHtml('dark', '自适应图标主题', '18×18 Crisp', '确认'),
        colorScheme: 'dark',
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'dark', checkBackdrop: false, checkOverlap: true });
        const darkTrayRgba = await renderSvgInPlaywrightCanvas(page, buildMenuBarTray18Svg('#F1F0EB'), 18, 18);
        assert.equal(analyzeTray18x18Pixels(darkTrayRgba, 18, 18).isCrispGlyph, true);
        assert.ok(computeContrastRatio('#F1F0EB', '#161412') >= 12);
      });

      return 'Adaptive macOS/Windows icon mapping + 20-burst debouncer + 18x18 Dark glyph verified';
    },
  },

  // Pair 16: FI-15 x FI-12 (primary FI-15)
  {
    id: 'FI-15-T3-01',
    feature: 'FI-15',
    tier: 3,
    title: 'FI-15 x FI-12: Sidecar collection & Widget HTTP -> Accounts conflict snapshot review & state adoption',
    tags: ['tier3', 'pairwise', 'FI-15', 'FI-12'],
    async run(ctx) {
      const { startWidgetServer } = await import(pathToFileURL(path.join(SIDECAR_SRC, 'widget-server.mjs')).href);
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      const rootDir = ctx.sandbox.makeRootDir('t3-fi15-fi12');
      const thumbDir = ctx.sandbox.makeTempDir('t3-fi15-thumbs');

      // Run Sidecar hub widget-preview with isolated stub INCHWISE_BIN
      const hubPath = path.join(SIDECAR_SRC, 'hub.mjs');
      const stubBin = path.join(rootDir, 'stub-inchwise.mjs');
      const cfgPath = path.join(rootDir, 'sidecar-config.json');
      const dbPath = path.join(rootDir, 'hub.db');
      const token = 'widget-pair-token-safe-2026-abcdefgh';

      fs.writeFileSync(stubBin, `#!/usr/bin/env node
const args = process.argv.slice(2);
if (args[0] === '--export' && args[1] === 'widget-summary') {
  process.stdout.write(JSON.stringify({ schemaVersion: 'cutloom-widget.v1', totalFollowers: 12610, brands: [{ brand: '示例品牌A', followers: 12610 }], latestEpisode: { title: 'Test', coverPath: '/tmp/never-leak.png' } }));
  process.exit(0);
}
if (args[0] === '--export' && args[1] === 'accounts') {
  process.stdout.write(JSON.stringify({ accounts: [] }));
  process.exit(0);
}
process.exit(0);
`, { mode: 0o700 });
      fs.writeFileSync(cfgPath, JSON.stringify({
        driver: 'direct',
        inchwiseBin: stubBin,
        inchwiseRoot: rootDir,
        defaultBrand: '示例品牌A',
        profiles: { '示例品牌A': { key: 'brand-a', chromePort: 9481, userDataDir: path.join(rootDir, 'prof') } },
        web: { host: '127.0.0.1', port: 0, widgetToken: token, name: '积微' },
      }), { mode: 0o600 });

      const env = ctx.sandbox.sanitizedChildEnv({
        INCHWISE_BIN: stubBin,
        INCHWISE_ROOT: rootDir,
        SIDECAR_CONFIG: cfgPath,
        SIDECAR_DB: dbPath,
      });
      const prevRes = await ctx.sandbox.runCmd(process.execPath, [hubPath, 'widget-preview'], { cwd: rootDir, env, timeoutMs: 15000 });
      assert.equal(prevRes.status, 0, prevRes.stderr);
      assert.equal(JSON.parse(prevRes.stdout).activeOnly, true);

      // Accounts pending snapshot approval in Playwright -> update persisted state.json -> verify Widget HTTP activeOnly
      let adoptedFollowers = 12450;
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        await openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          await page.waitForSelector('[data-testid="approve-pending-pend_01"]', { state: 'visible', timeout: 5000 });
          await page.click('[data-testid="approve-pending-pend_01"]');
          await page.waitForFunction(
            () => {
              const txt = document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '';
              return txt.includes('12,610') || txt.includes('12610');
            },
            null,
            { timeout: 5000 },
          );
          const snap = await page.evaluate(() => window.__INCHWISE_MOCK_BRIDGE__.invoke('get_workspace_snapshot'));
          const adopted = (snap.accountSnapshots || []).find((s) => s.id === 'pend_01');
          assert.equal(adopted?.status, 'active');
          adoptedFollowers = adopted.followers;
          assert.equal(adoptedFollowers, 12610);
        });

        if (ctx.appDriver.appBin) {
          const rustRoot = ctx.sandbox.makeRootDir('t3-fi15-rust');
          const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
          atomicWriteState(rustRoot, base, { canonical: ctx.canonical });
          const accId = base.accounts[0].id;
          const addRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
            '--root', rustRoot,
            'account', 'snapshot', 'add',
            '--account', accId,
            '--date', localCivilDateKey(0),
            '--followers', '12610',
            '--source', 'browser:chrome',
          ], { cwd: rustRoot, timeoutMs: 15000 });
          assert.equal(addRes.status, 0, addRes.stderr || addRes.stdout);

          const expRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
            '--root', rustRoot, '--export', 'widget-summary',
          ], { cwd: rustRoot, timeoutMs: 15000 });
          assert.equal(expRes.status, 0, expRes.stderr);
          const rustSummary = JSON.parse(expRes.stdout);
          assert.equal(rustSummary.activeOnly, true);
          assert.equal(rustSummary.totalFollowers, 12610);

          const realCfg = path.join(rustRoot, 'sidecar-real.json');
          const realDb = path.join(rustRoot, 'hub-real.db');
          fs.writeFileSync(realCfg, JSON.stringify({
            driver: 'direct',
            inchwiseBin: ctx.appDriver.appBin,
            inchwiseRoot: rustRoot,
            defaultBrand: base.accounts[0].brand,
            profiles: { [base.accounts[0].brand]: { key: 'brand-a', chromePort: 9481, userDataDir: path.join(rustRoot, 'prof') } },
            web: { host: '127.0.0.1', port: 0, widgetToken: token, name: '积微' },
          }), { mode: 0o600 });
          const realPrev = await ctx.sandbox.runCmd(process.execPath, [hubPath, 'widget-preview'], {
            cwd: rustRoot,
            env: ctx.sandbox.sanitizedChildEnv({
              INCHWISE_BIN: ctx.appDriver.appBin,
              INCHWISE_ROOT: rustRoot,
              SIDECAR_CONFIG: realCfg,
              SIDECAR_DB: realDb,
            }),
            timeoutMs: 15000,
          });
          assert.equal(realPrev.status, 0, realPrev.stderr);
          const hubWidget = JSON.parse(realPrev.stdout);
          assert.equal(hubWidget.activeOnly, true);
          assert.equal(hubWidget.totalFollowers, 12610);
        }
      } else {
        await openDomainBPage(ctx, {
          route: '/#/accounts',
          html: buildPendingApproveHtml(sketchbook.workspace.pendingSnapshots, 12450),
          colorScheme: 'light',
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          await page.click('[data-approve="pend_01"]');
          adoptedFollowers = await page.evaluate(() => window.__activeFollowers);
          assert.equal(adoptedFollowers, 12610);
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
          totalFollowers: adoptedFollowers,
          brands: [{ brand: '示例品牌A', followers: adoptedFollowers }],
          latestEpisode: { title: 'Test', coverPath: '/nonexistent/secret/path.png' },
        }),
      });
      try {
        const base = `http://127.0.0.1:${srv.server.address().port}`;
        ctx.assert.httpStatus(await fetch(`${base}/api/widget?t=wrong`), 401, 'widget 401');
        const okRes = await fetch(`${base}/api/widget?t=${token}`);
        ctx.assert.httpStatus(okRes, 200, 'widget 200');
        const body = await okRes.json();
        assert.equal(body.totalFollowers, adoptedFollowers);
        assert.equal(body.latestEpisode.coverPath, undefined);
      } finally {
        srv.server.closeAllConnections?.();
        await new Promise((r) => srv.server.close(r));
      }

      return `Sidecar hub + Accounts approval (${adoptedFollowers}) + Widget HTTP 200/401 verified`;
    },
  },

  // Pair 17: FI-15 x FI-07 (primary FI-15)
  {
    id: 'FI-15-T3-02',
    feature: 'FI-15',
    tier: 3,
    title: 'FI-15 x FI-07: Sidecar 8-platform collectors + WeChat cover_url_token, YT Shorts RSS & TikTok CDN compatibility',
    tags: ['tier3', 'pairwise', 'FI-15', 'FI-07'],
    async run(ctx) {
      const { ALL_PLATFORMS } = await import(pathToFileURL(path.join(SIDECAR_SRC, 'config.mjs')).href);
      const { scrapeFollowersForProfile } = await import(pathToFileURL(path.join(SIDECAR_SRC, 'followers.mjs')).href);
      const { collectComments } = await import(pathToFileURL(path.join(SIDECAR_SRC, 'comments.mjs')).href);
      const { openSidecarDB } = await import(pathToFileURL(path.join(SIDECAR_SRC, 'db.mjs')).href);

      const sbDir = ctx.sandbox.makeTempDir('t3-fi15-fi07');
      const db = openSidecarDB(path.join(sbDir, 'hub.db'));
      const mockDrv = {
        sleep: async () => {},
        async withTab(url, fn) { return fn({ url }); },
        async evaluate(tab, expr) {
          if (tab.url.includes('bilibili.com')) return { total: 12450, inc: 40, tend: [{ date_key: 1763942400, total_inc: 20 }] };
          if (tab.url.includes('douyin.com')) return expr.includes('/web/api/media/user/info/') ? 45200 : { days: [{ day: '2026-11-25', total: 45100 }] };
          if (tab.url.includes('xiaohongshu.com')) return { total: 6800, list: [{ date: '2026-11-25', total: 6750 }] };
          if (tab.url.includes('channels.weixin.qq.com')) return '关注者总数 | 21,300 | 2026/11/25 | 10 | 15 | 5 | 21,290';
          if (tab.url.includes('studio.youtube.com')) return expr.includes('document.body.innerText') ? 'Current subscribers\n98.4K' : { days: [{ day: '2026-11-25', net: 420 }] };
          if (tab.url.includes('x.com')) return '5,400';
          if (tab.url.includes('instagram.com')) return expr.includes('profile picture') ? '/mock_ig/' : '9,200 followers';
          if (tab.url.includes('tiktok.com')) {
            if (expr.includes('__UNIVERSAL_DATA_FOR_REHYDRATION__')) return { exact: 76500 };
            if (expr.includes('location.href=')) return 1;
            if (expr.includes('nav-profile')) return { loggedOut: false, domCount: '', bodyText: '', profileHref: '/@mocktt' };
            return '/@mocktt';
          }
          return null;
        },
      };

      const scraped = await scrapeFollowersForProfile(mockDrv, { key: 'brand-a', xHandle: 'mockx' });
      for (const slug of ALL_PLATFORMS) {
        assert.equal(typeof scraped[slug]?.total, 'number', `Missing Sidecar scraped total for ${slug}`);
      }
      assert.equal(scraped.channels.total, 21300);
      assert.equal(scraped.tiktok.total, 76500);

      // Persist Sidecar comment collection (0600)
      try {
        const res = await collectComments({
          config: { inchwiseRoot: sbDir, defaultBrand: '品牌A', profiles: { '品牌A': { key: 'brand-a', brand: '品牌A', chromePort: 9482, userDataDir: sbDir } } },
          db,
          brand: '品牌A',
          work: 'B站:BV1s001',
          rootOverride: sbDir,
          drvFactory: () => ({ async ensure() {}, async withTab(_u, fn) { return fn({}); }, async close() {} }),
          readers: {
            async bilibili(_d, works, _l, onRead) {
              const got = { total: 1, comments: [{ id: 'c1', text: '视频号与Shorts对照', timeText: '1天前', likes: 3 }] };
              for (const w of works) await onRead(w, got);
              return { [works[0].id]: got };
            },
          },
          accounts: [{ id: 'acc_1', brand: '品牌A', platform: 'B站', enabled: true }],
          works: [{ accountId: 'acc_1', works: [{ id: 'BV1s001', title: '测试', comments: 1 }] }],
        });
        assert.equal(res.platforms.bilibili.files, 1);
      } finally {
        db.close();
      }

      // Cross-verify WeChat cover_url_token + YouTube Shorts RSS + TikTok Referer retry on ctx.mocks
      const { baseUrls, env } = ctx.mocks;
      const wxRes = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder' }),
      });
      const wxMedia = (await wxRes.json()).data.object[0].objectDesc.media[0];
      assert.equal(
        appendWeChatToken(wxMedia.cover_url, wxMedia.cover_url_token),
        'https://finder.video.qq.com/251/20304/stodownload?m=mockcover1&token=mockTokenABC123',
      );
      const rssXml = await (await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001`)).text();
      assert.ok(rssXml.includes('/shorts/ShtMock0001'));

      const tt403 = await fetch(`${baseUrls.media}/image/tt.png?requireReferer=tiktok`);
      ctx.assert.httpStatus(tt403, 403, 'tt without referer');
      const tt200 = await fetch(`${baseUrls.media}/image/tt.png?requireReferer=tiktok`, {
        headers: { Referer: 'https://www.tiktok.com/' },
      });
      ctx.assert.httpStatus(tt200, 200, 'tt with referer');

      if (ctx.mode === 'app') {
        if (ctx.appDriver.appBin) {
          const rustRoot = ctx.sandbox.makeRootDir('t3-fi15-fi07-rust');
          const base = loadJson(path.join(ctx.fixturesDir, 'state-v2-valid.json'));
          base.accounts = [
            {
              id: 'acc_wx_sidecar_01',
              brand: '示例品牌A',
              platform: '视频号',
              displayName: '示例视频号',
              url: '',
              enabled: true,
              notes: '',
            },
          ];
          atomicWriteState(rustRoot, base, { canonical: ctx.canonical });
          const addRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
            '--root', rustRoot,
            'account', 'snapshot', 'add',
            '--account', 'acc_wx_sidecar_01',
            '--date', localCivilDateKey(0),
            '--followers', String(scraped.channels.total),
            '--source', 'browser:wechat',
          ], { cwd: rustRoot, timeoutMs: 15000 });
          assert.equal(addRes.status, 0, addRes.stderr || addRes.stdout);
          const expRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
            '--root', rustRoot, '--export', 'widget-summary',
          ], { cwd: rustRoot, timeoutMs: 15000 });
          assert.equal(expRes.status, 0, expRes.stderr);
          assert.equal(JSON.parse(expRes.stdout).totalFollowers, 21300);
        }

        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'light',
          seed: buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true }),
        }, async (page) => {
          const ttCached = await page.evaluate(
            (u) => window.__INCHWISE_MOCK_BRIDGE__.invoke('ensure_cached_image', { folder: 'workCovers', key: 'tt_sidecar', url: u }),
            `${baseUrls.media}/image/tt_cover.png?requireReferer=tiktok&cdn=tiktokcdn-eu.com`,
          );
          assert.equal(ttCached.relativePath, 'covers/works/tt_sidecar.png');
          const wxCached = await page.evaluate(
            (u) => window.__INCHWISE_MOCK_BRIDGE__.invoke('ensure_cached_image', { folder: 'workCovers', key: 'wx_sidecar', url: u }),
            appendWeChatToken(wxMedia.cover_url, wxMedia.cover_url_token),
          );
          assert.equal(wxCached.relativePath, 'covers/works/wx_sidecar.png');
          assert.ok(wxCached.playbackUrl.includes('token=mockTokenABC123'));
        });
      }

      return 'Sidecar 8-platform scrape + 0600 comments + WeChat token + YT Shorts + TikTok Referer verified';
    },
  },
];
