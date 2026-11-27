import assert from 'node:assert/strict';
import {
  auditSketchbookPage,
  buildEmptyArtSvg,
  buildSketchbookCss,
  DOMAIN_B_TOKENS,
  loadDomainBFixtures,
  normalizeCssColorInPage,
  openDomainBPage,
  verifyEmptyStateArts,
} from '../../lib/domain-b-visual-ext.mjs';
import { buildAppSeedFromDomainBWorkspace } from '../../lib/app-mock-bridge.mjs';

function buildTier2HarnessHtml({
  theme = 'light',
  longUsername = '超长创作者名称_CrossPlatform_Workspace_Creator_2026_测试长度溢出防护极限字符串',
  largeStat = '999,999,999,999',
  mockUrls = {},
  includePortal = false,
  includeReducedArts = false,
} = {}) {
  const emptyArts = ['review', 'works', 'day', 'fetching', 'allDone'];
  const portalMarkup = includePortal
    ? `<div id="portalModal" data-portal-modal="true" style="position:fixed;inset:0;display:flex;align-items:center;justify-content:center;background:rgba(0,0,0,0.22);z-index:80;">
        <div role="dialog" aria-label="Portal Test" style="width:360px;padding:18px;border-radius:12px;border:1px solid oklch(0.88 0.01 95 / 0.35);background:oklch(0.18 0.01 285 / 0.92);color:oklch(0.95 0.01 95);">
          <h3 style="margin:0 0 8px;">oklch() Portal Overlay</h3>
          <p style="margin:0 0 12px;color:oklch(0.76 0.01 285);">Mounted directly under body over #151518 #root</p>
          <button type="button" id="closePortalBtn">关闭浮层</button>
        </div>
      </div>`
    : '';

  const artsMarkup = includeReducedArts
    ? `<section class="grid-cards">
        ${emptyArts.map((id) => `<div class="sketch-card" data-card data-empty-art="${id}" aria-label="empty-${id}">${buildEmptyArtSvg(id)}</div>`).join('')}
      </section>`
    : '';

  const htmlThemeAttr = theme === 'auto' ? '' : ` data-sketch-theme="${theme}"`;
  return `<!doctype html>
  <html lang="zh-CN"${htmlThemeAttr}>
  <head>
    <meta charset="utf-8" />
    <style>
      ${buildSketchbookCss()}
      .long-name {
        max-width: 100%;
        overflow: hidden;
        text-overflow: ellipsis;
        white-space: nowrap;
      }
    </style>
  </head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar">
        <div style="font-weight:700;">积微 Inchwise</div>
        <div class="long-name" title="${longUsername}" data-testid="long-username">${longUsername}</div>
      </aside>
      <main class="main-stage">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <section class="sketch-card" data-card>
            <div class="muted">极限大数字防折行校验</div>
            <div style="font-size:26px;font-weight:700;white-space:nowrap;" data-stat data-testid="large-stat">${largeStat}</div>
            <div class="muted" data-testid="goto-configure-key">尚未配密钥 · 去配置密钥…</div>
          </section>
          <section class="sketch-card" data-card data-testid="wizard-boundary">
            <div id="step1">
              <div class="row-flex">
                <label><input type="radio" name="prov" value="monid" checked /> Monid</label>
                <label><input type="radio" name="prov" value="tikhub" /> TikHub</label>
                <label><input type="radio" name="prov" value="skip" /> 暂不配密钥</label>
              </div>
              <div class="field" style="margin-top:8px;">
                <label for="keyBox">API Key</label>
                <input id="keyBox" data-testid="wizard-key-input" type="password" value="monid_mock_placeholder_0001" />
              </div>
              <div class="row-flex">
                <button type="button" id="testBtn" data-testid="wizard-test-btn">测试连接</button>
                <button type="button" id="nextBtn" class="btn-primary" data-primary="true" data-testid="wizard-next-btn">下一步</button>
              </div>
              <div id="statusMsg" data-testid="wizard-status" class="muted" style="margin-top:8px;">idle</div>
            </div>
            <div id="step2" hidden>
              <div class="row-flex">
                <button type="button" id="backBtn" data-testid="wizard-back-btn">上一步</button>
                <button type="button" id="doneBtn" data-testid="wizard-done-btn">完成</button>
              </div>
            </div>
          </section>
          ${artsMarkup}
        </div>
      </main>
    </div>
    ${portalMarkup}
    <script>
      const MONID_URL = ${JSON.stringify(mockUrls.monid || '')};
      let reqSeq = 0;
      document.getElementById('nextBtn')?.addEventListener('click', () => {
        document.getElementById('step1').hidden = true;
        document.getElementById('step2').hidden = false;
      });
      document.getElementById('backBtn')?.addEventListener('click', () => {
        document.getElementById('step2').hidden = true;
        document.getElementById('step1').hidden = false;
      });
      document.getElementById('testBtn')?.addEventListener('click', async () => {
        const prov = document.querySelector('input[name="prov"]:checked')?.value || 'monid';
        const status = document.getElementById('statusMsg');
        if (prov === 'skip') {
          status.textContent = 'skip-offline-ready';
          return;
        }
        const raw = (document.getElementById('keyBox').value || '').trim().replace(/^Bearer\\s+/i, '');
        const mySeq = ++reqSeq;
        status.textContent = 'testing-' + mySeq;
        try {
          const res = await fetch(MONID_URL + '/v1/wallet/balance', {
            headers: raw ? { Authorization: 'Bearer ' + raw } : {},
            signal: AbortSignal.timeout(120),
          });
          if (mySeq !== reqSeq) return; // stale-response guard
          if (!res.ok) {
            status.textContent = '连接失败（HTTP ' + res.status + '），请检查 API Key 是否有效';
            return;
          }
          const data = await res.json();
          if (mySeq !== reqSeq) return;
          status.textContent = 'ok-$' + Number(data.balanceUsd).toFixed(2) + '-seq-' + mySeq;
        } catch (err) {
          if (mySeq !== reqSeq) return;
          status.textContent = '网络超时或异常：请稍后重试';
        }
      });
    </script>
  </body>
  </html>`;
}

export const cases = [
  {
    id: 'FI-11-T2-01',
    feature: 'FI-11',
    tier: 2,
    title: 'Narrow viewports (1280x800 & 900x640) + extra-long username & 12-digit stat anti-overflow/anti-wrap',
    tags: ['viewport', 'overflow', 'bva'],
    async run(ctx) {
      if (ctx.mode === 'app') {
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        const hugeFixture = JSON.parse(JSON.stringify(sketchbook));
        hugeFixture.workspace.accounts[0].displayName = '超长创作者名称_CrossPlatform_Workspace_Creator_2026_测试长度溢出防护极限字符串';
        hugeFixture.workspace.accounts[0].followers = 999999999999;
        hugeFixture.workspace.accounts[0].series30d = [999999990000, 999999999999];
        const seed = buildAppSeedFromDomainBWorkspace(hugeFixture, { withAccounts: true });
        for (const vp of [{ width: 1280, height: 800 }, { width: 900, height: 640 }]) {
          await openDomainBPage(ctx, {
            route: '/',
            colorScheme: 'light',
            viewport: vp,
            seed,
            localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
          }, async (page) => {
            const audit = await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
            assert.equal(audit.horizontalOverflow, false);
            const statHeight = await page.evaluate(() => document.querySelector('[data-testid="today-hero-total"]').getBoundingClientRect().height);
            assert.ok(statHeight < 56, `Large numeric stat wrapped unexpectedly: height=${statHeight}`);
          });
        }
        return 'Real SPA 1280x800 and 900x640 narrow layouts passed with zero overflow/wrap';
      }

      for (const vp of [{ width: 1280, height: 800 }, { width: 900, height: 640 }]) {
        await openDomainBPage(ctx, {
          route: '/',
          html: buildTier2HarnessHtml({ theme: 'light' }),
          colorScheme: 'light',
          viewport: vp,
        }, async (page) => {
          const audit = await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          assert.equal(audit.horizontalOverflow, false);
          const statHeight = await page.evaluate(() => document.querySelector('[data-testid="large-stat"]').getBoundingClientRect().height);
          assert.ok(statHeight < 48, `Large numeric stat wrapped unexpectedly: height=${statHeight}`);
        });
      }
      return '1280x800 and 900x640 narrow layouts passed with zero overflow/wrap';
    },
  },
  {
    id: 'FI-11-T2-02',
    feature: 'FI-11',
    tier: 2,
    title: 'Skip ("暂不配密钥") completes with zero external network calls and keeps in-place guidance',
    tags: ['skip', 'offline', 'byok'],
    async run(ctx) {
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
          const dialog = page.locator('[data-testid="byok-wizard-dialog"][open]');
          await dialog.waitFor({ state: 'visible', timeout: 5000 });
          await page.click('[data-testid="gateway-option-none"]');
          await page.waitForSelector('[data-testid="gateway-none-note"]', { state: 'visible' });
          await page.click('[data-testid="wizard-skip-gateway-finish"]');
          await page.waitForFunction(() => !document.querySelector('[data-testid="byok-wizard-dialog"]')?.hasAttribute('open'));
          assert.equal(ctx.mocks.mocks.monid.requests.length, 0);
          assert.equal(ctx.mocks.mocks.tikhub.requests.length, 0);
          assert.equal(ctx.mocks.mocks.deepseek.chatRequests.length, 0);
          const prompt = page.locator('[data-testid="goto-configure-key"]').first();
          assert.equal(await prompt.isVisible(), true);
          assert.ok((await prompt.textContent()).includes('去配置密钥'));
          return 'Real SPA skip mode emitted 0 external API calls';
        });
      }

      return openDomainBPage(ctx, {
        route: '/',
        html: buildTier2HarnessHtml({ theme: 'light', mockUrls: ctx.mocks.baseUrls }),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        await page.check('input[name="prov"][value="skip"]');
        await page.click('[data-testid="wizard-test-btn"]');
        const st = await page.textContent('[data-testid="wizard-status"]');
        assert.equal(st, 'skip-offline-ready');
        assert.equal(ctx.mocks.mocks.monid.requests.length, 0);
        assert.equal(ctx.mocks.mocks.tikhub.requests.length, 0);
        assert.equal(ctx.mocks.mocks.deepseek.chatRequests.length, 0);
        assert.ok((await page.textContent('[data-testid="goto-configure-key"]')).includes('去配置密钥'));
        return 'skip mode emitted 0 external API calls';
      });
    },
  },
  {
    id: 'FI-11-T2-03',
    feature: 'FI-11',
    tier: 2,
    title: 'BYOK test-connection 401/500/timeout failure errors never echo plaintext API key + Bearer prefix normalization',
    tags: ['security', 'secret-leak', 'error-handling', 'timeout'],
    async run(ctx) {
      const secretToken = ['monid', 'live', 'testsecret987654'].join('_');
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
          await page.waitForSelector('[data-testid="byok-wizard-dialog"][open]', { state: 'visible' });
          await page.click('[data-testid="gateway-option-monid"]');
          await page.getByLabel('Monid API Key').fill(`  Bearer ${secretToken}  `);

          try {
            // 401 fault + verify key never echoed + Bearer prefix normalized
            ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 401 });
            await page.click('[data-testid="test-gateway-btn"]');
            await page.waitForFunction(() => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('401'));
            const fb401 = await page.textContent('[data-testid="gateway-test-feedback"]');
            ctx.assert.noSensitiveLeak(fb401, [secretToken], '401 UI feedback');
            const domText401 = await page.evaluate(() => document.body.innerText);
            assert.equal(domText401.includes(secretToken), false, '401 DOM must never echo plaintext token');
            const sentAuth = ctx.mocks.mocks.monid.requests.at(-1)?.auth || '';
            assert.equal(sentAuth, `Bearer ${secretToken}`);

            // 500 fault
            ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 500 });
            await page.click('[data-testid="test-gateway-btn"]');
            await page.waitForFunction(() => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('500'));
            const fb500 = await page.textContent('[data-testid="gateway-test-feedback"]');
            ctx.assert.noSensitiveLeak(fb500, [secretToken], '500 UI feedback');
            const domText500 = await page.evaluate(() => document.body.innerText);
            assert.equal(domText500.includes(secretToken), false, '500 DOM must never echo plaintext token');

            // Network timeout fault via AbortSignal.timeout
            ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { delayMs: 300 });
            await page.evaluate(() => window.__INCHWISE_SET_MOCK_FAULT__('gatewayTimeoutMs', 120));
            await page.click('[data-testid="test-gateway-btn"]');
            await page.waitForFunction(
              () => {
                const txt = document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent || '';
                return /timeout|timed out|超时|abort/i.test(txt);
              },
              null,
              { timeout: 5000 },
            );
            const fbTimeout = await page.textContent('[data-testid="gateway-test-feedback"]');
            ctx.assert.noSensitiveLeak(fbTimeout, [secretToken], 'timeout UI feedback');
            const domTextTimeout = await page.evaluate(() => document.body.innerText);
            assert.equal(domTextTimeout.includes(secretToken), false, 'timeout DOM must never echo plaintext token');
          } finally {
            ctx.mocks.mocks.monid.clearFaults();
            await page.evaluate(() => window.__INCHWISE_CLEAR_MOCK_FAULTS__());
          }
          return 'Real SPA 401/500/timeout key-redaction and Bearer-strip verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/',
        html: buildTier2HarnessHtml({ theme: 'light', mockUrls: ctx.mocks.baseUrls }),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        // Test 401 fault + verify key never echoed in DOM
        ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 401 });
        await page.fill('[data-testid="wizard-key-input"]', `  Bearer ${secretToken}  `);
        await page.click('[data-testid="wizard-test-btn"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="wizard-status"]').textContent.includes('HTTP 401'));
        const domText401 = await page.evaluate(() => document.body.innerText);
        ctx.assert.noSensitiveLeak(domText401, [secretToken], '401 UI error text');

        // Verify Authorization header stripped duplicate Bearer prefix
        const sentAuth = ctx.mocks.mocks.monid.requests.at(-1)?.auth || '';
        assert.equal(sentAuth, `Bearer ${secretToken}`);

        // Test 500 fault
        ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: 500 });
        await page.click('[data-testid="wizard-test-btn"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="wizard-status"]').textContent.includes('HTTP 500'));
        const domText500 = await page.evaluate(() => document.body.innerText);
        ctx.assert.noSensitiveLeak(domText500, [secretToken], '500 UI error text');

        // Test network timeout / abort fault
        ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { delayMs: 250 });
        await page.click('[data-testid="wizard-test-btn"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="wizard-status"]').textContent.includes('网络超时'));
        const domTextTimeout = await page.evaluate(() => document.body.innerText);
        ctx.assert.noSensitiveLeak(domTextTimeout, [secretToken], 'timeout UI error text');
        ctx.mocks.mocks.monid.clearFaults();
        return '401/500/timeout key-redaction and Bearer-strip verified';
      });
    },
  },
  {
    id: 'FI-11-T2-04',
    feature: 'FI-11',
    tier: 2,
    title: 'Step 1/2 Back preserves selection & rapid double-click "测试连接" stale-response guard',
    tags: ['concurrency', 'wizard', 'state-preservation'],
    async run(ctx) {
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
          await page.waitForSelector('[data-testid="byok-wizard-dialog"][open]', { state: 'visible' });
          await page.click('[data-testid="gateway-option-tikhub"]');
          assert.equal(await page.getAttribute('[data-testid="gateway-option-tikhub"]', 'aria-checked'), 'true');
          await page.click('[data-testid="wizard-next-step"]');
          await page.waitForSelector('[data-testid="wizard-prev-step"]', { state: 'visible' });
          await page.click('[data-testid="wizard-prev-step"]');
          await page.waitForSelector('[data-testid="gateway-option-tikhub"]', { state: 'visible' });
          assert.equal(
            await page.getAttribute('[data-testid="gateway-option-tikhub"]', 'aria-checked'),
            'true',
            'Step 1 selection must survive Back',
          );

          await page.click('[data-testid="gateway-option-monid"]');
          await page.getByLabel('Monid API Key').fill('monid_live_mock_placeholder_0001');
          try {
            ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', {
              status: 200,
              delayMs: 140,
              body: { balanceUsd: 1.11, heldUsd: 0, freeCreditUsd: 0, currency: 'USD', accountId: 'stale' },
            });
            await page.click('[data-testid="test-gateway-btn"]');
            ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', {
              status: 200,
              delayMs: 0,
              body: { balanceUsd: 99.99, heldUsd: 0, freeCreditUsd: 0, currency: 'USD', accountId: 'fresh' },
            });
            await page.click('[data-testid="test-gateway-btn"]');
            await page.waitForFunction(() => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('99.99'));
            await new Promise((r) => setTimeout(r, 200));
            const finalStatus = await page.textContent('[data-testid="gateway-test-feedback"]');
            assert.ok(finalStatus.includes('99.99'), `Expected 99.99 (latest) to win, got ${finalStatus}`);
            assert.equal(finalStatus.includes('1.11'), false, `Stale response 1.11 overwrote latest: ${finalStatus}`);
            return `Real SPA Back preservation & stale-guard verified (${finalStatus})`;
          } finally {
            ctx.mocks.mocks.monid.clearFaults();
          }
        });
      }

      return openDomainBPage(ctx, {
        route: '/',
        html: buildTier2HarnessHtml({ theme: 'light', mockUrls: ctx.mocks.baseUrls }),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        await page.check('input[name="prov"][value="tikhub"]');
        await page.click('[data-testid="wizard-next-btn"]');
        await page.waitForSelector('#step2:not([hidden])');
        await page.click('[data-testid="wizard-back-btn"]');
        await page.waitForSelector('#step1:not([hidden])');
        assert.equal(await page.isChecked('input[name="prov"][value="tikhub"]'), true, 'Step 1 selection must survive Back');

        await page.check('input[name="prov"][value="monid"]');
        ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { delayMs: 80 });
        await page.click('[data-testid="wizard-test-btn"]');
        ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { delayMs: 0 });
        await page.click('[data-testid="wizard-test-btn"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="wizard-status"]').textContent.includes('seq-2'));
        await new Promise((r) => setTimeout(r, 120));
        const finalStatus = await page.textContent('[data-testid="wizard-status"]');
        assert.ok(finalStatus.includes('seq-2'), `Expected seq-2 to win, got ${finalStatus}`);
        return `Back preservation & stale-guard verified (${finalStatus})`;
      });
    },
  },
  {
    id: 'FI-11-T2-05',
    feature: 'FI-11',
    tier: 2,
    title: 'Rapid repeated Light<->Dark theme toggling leaves zero stale styles',
    tags: ['theme-toggle', 'stress'],
    async run(ctx) {
      const seed = ctx.mode === 'app'
        ? buildAppSeedFromDomainBWorkspace(loadDomainBFixtures(ctx.fixturesDir).sketchbook, { withAccounts: true })
        : null;

      return openDomainBPage(ctx, {
        route: '/',
        html: buildTier2HarnessHtml({ theme: 'auto' }),
        colorScheme: 'light',
        seed,
        localStorage: ctx.mode === 'app' ? { 'inchwise.ui.onboardingCompleted': 'true' } : null,
      }, async (page) => {
        for (let i = 0; i < 11; i += 1) {
          const next = i % 2 === 0 ? 'dark' : 'light';
          await page.emulateMedia({ colorScheme: next });
        }
        const darkAudit = await auditSketchbookPage(page, { theme: 'dark', checkBackdrop: true, checkOverlap: true });
        await page.emulateMedia({ colorScheme: 'light' });
        const lightAudit = await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        assert.equal(lightAudit.bgColor, 'rgb(255, 255, 255)');
        assert.equal(darkAudit.bgColor, 'rgb(21, 21, 24)');
        return '10 rapid Light<->Dark toggles left zero stale styles';
      });
    },
  },
  {
    id: 'FI-11-T2-06',
    feature: 'FI-11',
    tier: 2,
    title: '<body>-level portal over Dark #151518 #root + oklch() color audit + prefers-reduced-motion: reduce',
    tags: ['portal', 'oklch', 'reduced-motion'],
    async run(ctx) {
      if (ctx.mode === 'app') {
        const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
        const emptySeed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: false,
          monidConfigured: false,
          tikhubConfigured: false,
        });
        let modalContrast = 0;
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'dark',
          reducedMotion: true,
          seed: emptySeed,
        }, async (page) => {
          const oklchResolved = await normalizeCssColorInPage(page, 'oklch(0.95 0.01 95)');
          assert.ok(oklchResolved.r > 230 && oklchResolved.g > 230 && oklchResolved.b > 220);
          await page.waitForSelector('[data-testid="byok-wizard-dialog"][open]', { state: 'visible' });
          const audit = await auditSketchbookPage(page, { theme: 'dark', checkBackdrop: true, checkOverlap: true });
          modalContrast = audit.contrast;
        });

        await openDomainBPage(ctx, {
          route: '/#/review',
          colorScheme: 'dark',
          reducedMotion: true,
          seed: emptySeed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          const arts = await verifyEmptyStateArts(page, ['review'], { reducedMotion: true });
          assert.equal(arts.every((a) => a.activeAnimations === 0), true);
        });
        await openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'dark',
          reducedMotion: true,
          seed: emptySeed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          const arts = await verifyEmptyStateArts(page, ['works'], { reducedMotion: true });
          assert.equal(arts.every((a) => a.activeAnimations === 0), true);
        });
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'dark',
          reducedMotion: true,
          seed: emptySeed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          const arts = await verifyEmptyStateArts(page, ['day'], { reducedMotion: true });
          assert.equal(arts.every((a) => a.activeAnimations === 0), true);
        });

        const fetchingSeed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          withWorks: false,
          slowRefreshDelayMs: 4000,
        });
        await openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'dark',
          reducedMotion: true,
          seed: fetchingSeed,
          useMockBridge: true,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          await page.click('[data-testid="today-refresh-all-btn"]');
          await page.waitForSelector('[data-empty-art="fetching"]', { timeout: 5000 });
          const arts = await verifyEmptyStateArts(page, ['fetching'], { reducedMotion: true });
          assert.equal(arts.every((a) => a.activeAnimations === 0), true);
        });

        const allDoneSeed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          withWorks: true,
          allReviewed: true,
        });
        await openDomainBPage(ctx, {
          route: '/#/review',
          colorScheme: 'dark',
          reducedMotion: true,
          seed: allDoneSeed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true', 'inchwise.ui.reviewOnlyPending': 'true' },
        }, async (page) => {
          await page.waitForSelector('[data-empty-art="allDone"]', { timeout: 5000 });
          const arts = await verifyEmptyStateArts(page, ['allDone'], { reducedMotion: true });
          assert.equal(arts.every((a) => a.activeAnimations === 0), true);
        });

        return `Real SPA dark dialog contrast ok (${modalContrast.toFixed(2)}:1), 5 arts paused under reduced-motion`;
      }

      return openDomainBPage(ctx, {
        route: '/',
        html: buildTier2HarnessHtml({ theme: 'dark', includePortal: true, includeReducedArts: true }),
        colorScheme: 'dark',
        reducedMotion: true,
      }, async (page) => {
        const oklchResolved = await normalizeCssColorInPage(page, 'oklch(0.95 0.01 95)');
        assert.ok(oklchResolved.r > 230 && oklchResolved.g > 230 && oklchResolved.b > 220);

        const audit = await auditSketchbookPage(page, { theme: 'dark', checkBackdrop: true, checkOverlap: true });
        const arts = await verifyEmptyStateArts(page, ['review', 'works', 'day', 'fetching', 'allDone'], { reducedMotion: true });
        assert.equal(arts.every((a) => a.activeAnimations === 0), true);
        return `body portal oklch contrast ok (${audit.contrast.toFixed(2)}:1), 5 arts paused under reduced-motion`;
      });
    },
  },
];
