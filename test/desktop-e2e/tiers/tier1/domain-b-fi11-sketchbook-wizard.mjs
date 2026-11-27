import assert from 'node:assert/strict';
import {
  auditSketchbookPage,
  buildEmptyArtSvg,
  buildSketchbookCss,
  DOMAIN_B_TOKENS,
  loadDomainBFixtures,
  openDomainBPage,
  verifyEmptyStateArts,
} from '../../lib/domain-b-visual-ext.mjs';
import { buildAppSeedFromDomainBWorkspace } from '../../lib/app-mock-bridge.mjs';

function buildDesignSystemHtml({ theme = 'light', includeArts = false, includeWizard = false, mockUrls = {} } = {}) {
  const emptyArts = ['review', 'works', 'day', 'fetching', 'allDone'];
  const artBlocks = includeArts
    ? `<section class="grid-cards" data-testid="empty-arts-gallery">
        ${emptyArts.map((id) => `
          <div class="sketch-card" data-card data-empty-art="${id}" aria-label="empty-art-${id}">
            ${buildEmptyArtSvg(id)}
            <div style="font-weight:600;margin-top:8px;">${id}</div>
            <div class="muted">手绘风空状态插画 (${id})</div>
          </div>
        `).join('')}
      </section>`
    : '';

  const wizardHtml = includeWizard
    ? `<section class="sketch-card" data-card data-testid="byok-wizard">
        <div class="row-flex" style="justify-content:space-between;margin-bottom:12px;">
          <h2 style="margin:0;">首次配置 BYOK 数据源向导</h2>
          <span class="muted tabular-nums" data-testid="wizard-step-badge" data-stat>Step <span id="stepNum">1</span> / 2</span>
        </div>
        <div id="step1" data-testid="wizard-step-1">
          <div class="grid-cards" style="margin-bottom:12px;">
            <label style="cursor:pointer;border:1px solid var(--ink-border);border-radius:8px;padding:12px;background:var(--subtle-paper);display:block;">
              <input type="radio" name="provider" value="monid" checked />
              <strong>Monid（推荐）</strong>
              <p class="muted">单一钱包按次计费 · 约 $0.002/次</p>
              <a href="https://monid.ai" target="_blank" rel="noreferrer">打开 Monid 官网 ↗</a>
            </label>
            <label style="cursor:pointer;border:1px solid var(--ink-border);border-radius:8px;padding:12px;background:var(--subtle-paper);display:block;">
              <input type="radio" name="provider" value="tikhub" />
              <strong>TikHub 直连</strong>
              <p class="muted">6 平台直连网关 · 按点数计费</p>
              <a href="https://api.tikhub.io" target="_blank" rel="noreferrer">打开 TikHub 官网 ↗</a>
            </label>
            <label style="cursor:pointer;border:1px solid var(--ink-border);border-radius:8px;padding:12px;background:var(--subtle-paper);display:block;">
              <input type="radio" name="provider" value="skip" />
              <strong>暂不配密钥</strong>
              <p class="muted">本地手工 / CSV / 浏览器助手免费模式</p>
            </label>
          </div>
          <div class="field">
            <label for="dsKeyInput">数据源 API Key</label>
            <input id="dsKeyInput" data-testid="wizard-ds-key" type="password" value="monid_mock_placeholder_0001" />
          </div>
          <div class="row-flex">
            <button type="button" id="testDsBtn" data-testid="wizard-test-ds">测试连接</button>
            <button type="button" id="nextStepBtn" class="btn-primary" data-primary="true" data-testid="wizard-next">下一步 →</button>
          </div>
          <div id="dsTestResult" data-testid="wizard-ds-result" class="muted" style="margin-top:8px;"></div>
        </div>
        <div id="step2" data-testid="wizard-step-2" hidden>
          <p class="muted">可选 Step 2：配置 DeepSeek / OpenAI-Compatible AI 复盘与拆解</p>
          <div class="field">
            <label for="aiBaseUrl">Base URL</label>
            <input id="aiBaseUrl" data-testid="wizard-ai-baseurl" type="text" value="${mockUrls.deepseek || ''}" />
          </div>
          <div class="field">
            <label for="aiModel">Model</label>
            <input id="aiModel" data-testid="wizard-ai-model" type="text" value="deepseek-chat" />
          </div>
          <div class="field">
            <label for="aiKeyInput">AI API Key</label>
            <input id="aiKeyInput" data-testid="wizard-ai-key" type="password" value="sk-mock-placeholder-0001" />
          </div>
          <div class="row-flex">
            <button type="button" id="backStepBtn" data-testid="wizard-back">← 上一步</button>
            <button type="button" id="testAiBtn" data-testid="wizard-test-ai">测试连接</button>
            <button type="button" id="probeAiChatBtn" data-testid="wizard-probe-ai-chat">测试洞察对话</button>
            <button type="button" id="finishWizardBtn" data-testid="wizard-finish">完成配置</button>
          </div>
          <div id="aiTestResult" data-testid="wizard-ai-result" class="muted" style="margin-top:8px;"></div>
        </div>
        <div id="wizardDone" data-testid="wizard-done" hidden>
          <p>已完成向导配置，主工作区就绪。</p>
        </div>
      </section>`
    : '';

  const htmlThemeAttr = theme === 'auto' ? '' : ` data-sketch-theme="${theme}"`;
  const themeLabel = theme === 'auto' ? 'auto' : theme;
  return `<!doctype html>
  <html lang="zh-CN"${htmlThemeAttr}>
  <head>
    <meta charset="utf-8" />
    <style>${buildSketchbookCss()}</style>
  </head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar" data-testid="sidebar">
        <div style="font-weight:700;font-size:16px;">积微 Inchwise</div>
        <button type="button" class="chip active">今天</button>
        <button type="button" class="chip">账号</button>
        <button type="button" class="chip">设置</button>
        <div style="margin-top:auto;" class="muted">素描本主题：${themeLabel}</div>
      </aside>
      <main class="main-stage">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <header class="row-flex" style="justify-content:space-between;">
            <h1 style="margin:0;">素描本工作区 (${themeLabel})</h1>
            <button type="button" id="themeSwitchBtn" data-testid="theme-switch">切换主题</button>
          </header>
          <section class="sketch-card" data-card>
            <div class="muted">全平台总粉丝</div>
            <div style="font-size:28px;font-weight:700;" data-stat data-testid="hero-total">117,650</div>
            <div class="row-flex" style="margin-top:8px;">
              <span class="muted">今日净增</span>
              <span data-stat data-testid="hero-delta">+588</span>
            </div>
            ${includeWizard ? '' : '<div style="margin-top:12px;"><button type="button" class="btn-primary" data-primary="true">刷新数据</button></div>'}
          </section>
          <section class="sketch-card" data-card data-testid="inplace-guidance" id="inplaceGuidance">
            <div class="row-flex" style="justify-content:space-between;">
              <span>尚未配置数据源密钥，当前仅显示本地记录</span>
              <button type="button" id="openWizardPromptBtn" data-testid="goto-configure-key">去配置密钥…</button>
            </div>
            <div id="guidanceState" data-testid="guidance-state" class="muted" style="margin-top:6px;">ready</div>
          </section>
          ${artBlocks}
          ${wizardHtml}
        </div>
      </main>
    </div>
    <script>
      const MOCK_MONID_BASE = ${JSON.stringify(mockUrls.monid || '')};
      const MOCK_TIKHUB_BASE = ${JSON.stringify(mockUrls.tikhub || '')};
      const MOCK_DEEPSEEK_BASE = ${JSON.stringify(mockUrls.deepseek || '')};
      document.getElementById('themeSwitchBtn')?.addEventListener('click', () => {
        const cur = document.documentElement.getAttribute('data-sketch-theme')
          || (window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
        document.documentElement.setAttribute('data-sketch-theme', cur === 'dark' ? 'light' : 'dark');
      });
      document.getElementById('openWizardPromptBtn')?.addEventListener('click', () => {
        const st = document.getElementById('guidanceState');
        if (st) st.textContent = 'opened-byok-wizard';
      });
      const step1 = document.getElementById('step1');
      const step2 = document.getElementById('step2');
      const done = document.getElementById('wizardDone');
      const stepNum = document.getElementById('stepNum');
      document.getElementById('nextStepBtn')?.addEventListener('click', () => {
        if (step1) step1.hidden = true;
        if (step2) step2.hidden = false;
        if (stepNum) stepNum.textContent = '2';
      });
      document.getElementById('backStepBtn')?.addEventListener('click', () => {
        if (step2) step2.hidden = true;
        if (step1) step1.hidden = false;
        if (stepNum) stepNum.textContent = '1';
      });
      document.getElementById('finishWizardBtn')?.addEventListener('click', () => {
        if (step2) step2.hidden = true;
        if (done) done.hidden = false;
      });
      document.getElementById('testDsBtn')?.addEventListener('click', async () => {
        const selected = document.querySelector('input[name="provider"]:checked')?.value || 'monid';
        const rawKey = (document.getElementById('dsKeyInput')?.value || '').trim().replace(/^Bearer\\s+/i, '');
        const out = document.getElementById('dsTestResult');
        if (selected === 'skip') {
          out.textContent = '已选择暂不配密钥，跳过联网校验';
          return;
        }
        try {
          if (selected === 'monid') {
            const res = await fetch(MOCK_MONID_BASE + '/v1/wallet/balance', {
              headers: { Authorization: 'Bearer ' + rawKey }
            });
            const data = await res.json();
            if (!res.ok) throw new Error('HTTP ' + res.status);
            out.textContent = 'Monid 连接成功 · 余额 $' + Number(data.balanceUsd).toFixed(2);
          } else {
            const res = await fetch(MOCK_TIKHUB_BASE + '/api/v1/tikhub/user/get_user_info', {
              headers: { Authorization: 'Bearer ' + rawKey }
            });
            const data = await res.json();
            if (!res.ok) throw new Error('HTTP ' + res.status);
            out.textContent = 'TikHub 连接成功 · 余额 $' + Number(data.user_data.balance).toFixed(2);
          }
        } catch (err) {
          out.textContent = '连接失败：' + (err && err.message ? err.message : String(err));
        }
      });
      document.getElementById('testAiBtn')?.addEventListener('click', async () => {
        const base = (document.getElementById('aiBaseUrl')?.value || MOCK_DEEPSEEK_BASE).replace(/\\/+$/, '');
        const rawKey = (document.getElementById('aiKeyInput')?.value || '').trim();
        const out = document.getElementById('aiTestResult');
        try {
          const res = await fetch(base + '/models', {
            headers: { Authorization: 'Bearer ' + rawKey }
          });
          const data = await res.json();
          if (!res.ok) throw new Error('HTTP ' + res.status);
          out.textContent = 'AI 连接成功 · 模型数 ' + (Array.isArray(data.data) ? data.data.length : 0);
        } catch (err) {
          out.textContent = 'AI 连接失败：' + (err && err.message ? err.message : String(err));
        }
      });
      document.getElementById('probeAiChatBtn')?.addEventListener('click', async () => {
        const base = (document.getElementById('aiBaseUrl')?.value || MOCK_DEEPSEEK_BASE).replace(/\\/+$/, '');
        const rawKey = (document.getElementById('aiKeyInput')?.value || '').trim();
        const model = (document.getElementById('aiModel')?.value || 'deepseek-chat').trim();
        const out = document.getElementById('aiTestResult');
        try {
          const res = await fetch(base + '/chat/completions', {
            method: 'POST',
            headers: {
              Authorization: 'Bearer ' + rawKey,
              'Content-Type': 'application/json',
            },
            body: JSON.stringify({
              model,
              messages: [{ role: 'user', content: '请用一句话总结近期增长指标' }],
            }),
          });
          const data = await res.json();
          if (!res.ok) throw new Error('HTTP ' + res.status);
          out.textContent = 'AI 对话探针成功 · ' + (data.model || model);
        } catch (err) {
          out.textContent = 'AI 对话失败：' + (err && err.message ? err.message : String(err));
        }
      });
    </script>
  </body>
  </html>`;
}

export const cases = [
  {
    id: 'FI-11-T1-01',
    feature: 'FI-11',
    tier: 1,
    title: 'Sketchbook Light theme tokens (#FFFFFF/#F9F9F8/#1A1A1D), 24px grid + 16px dots, contrast >= 4.5:1',
    tags: ['sketchbook', 'light-theme', 'backdrop'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      assert.equal(sketchbook.tokens.light.paper, DOMAIN_B_TOKENS.light.paper);
      const seed = ctx.mode === 'app'
        ? buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true })
        : null;

      return openDomainBPage(ctx, {
        route: '/',
        html: buildDesignSystemHtml({ theme: 'light' }),
        colorScheme: 'light',
        seed,
      }, async (page) => {
        const audit = await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        const colors = await page.evaluate(() => {
          const bodyCs = getComputedStyle(document.body);
          const htmlCs = getComputedStyle(document.documentElement);
          const transparent = !bodyCs.backgroundColor || bodyCs.backgroundColor === 'rgba(0, 0, 0, 0)' || bodyCs.backgroundColor === 'transparent';
          return {
            paper: transparent ? htmlCs.backgroundColor : bodyCs.backgroundColor,
            sidebar: getComputedStyle(document.querySelector('[data-testid="sidebar"], aside')).backgroundColor,
            ink: transparent ? htmlCs.color : bodyCs.color,
          };
        });
        assert.equal(colors.paper, 'rgb(255, 255, 255)');
        assert.equal(colors.sidebar, 'rgb(249, 249, 248)');
        assert.equal(colors.ink, 'rgb(26, 26, 29)');
        return `light paperLum=${audit.bgLum.toFixed(3)} contrast=${audit.contrast.toFixed(2)} backdrop=${audit.backdropOk}`;
      });
    },
  },
  {
    id: 'FI-11-T1-02',
    feature: 'FI-11',
    tier: 1,
    title: 'Sketchbook Dark theme real-time switching (#151518/#19191C/#F1F0EB) & fine ink borders',
    tags: ['sketchbook', 'dark-theme', 'theme-switch'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      const seed = ctx.mode === 'app'
        ? buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true })
        : null;

      return openDomainBPage(ctx, {
        route: '/',
        html: buildDesignSystemHtml({ theme: 'auto' }),
        colorScheme: 'light',
        seed,
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true });
        await page.emulateMedia({ colorScheme: 'dark' });
        await page.waitForTimeout(350);
        const darkAudit = await auditSketchbookPage(page, { theme: 'dark', checkBackdrop: true, checkOverlap: true });
        const darkColors = await page.evaluate(() => {
          const bodyCs = getComputedStyle(document.body);
          const htmlCs = getComputedStyle(document.documentElement);
          const transparent = !bodyCs.backgroundColor || bodyCs.backgroundColor === 'rgba(0, 0, 0, 0)' || bodyCs.backgroundColor === 'transparent';
          const card = document.querySelector('.sketch-card:not(.sketch-card--subtle), [data-card]');
          const sb = document.querySelector('[data-testid="sidebar"], aside');
          return {
            paper: transparent ? htmlCs.backgroundColor : bodyCs.backgroundColor,
            sidebar: getComputedStyle(sb).backgroundColor,
            ink: transparent ? htmlCs.color : bodyCs.color,
            borderWidth: parseFloat(getComputedStyle(card).borderTopWidth),
          };
        });
        assert.equal(darkColors.paper, 'rgb(21, 21, 24)');
        assert.ok(darkColors.sidebar === 'rgb(25, 25, 28)' || darkColors.sidebar === 'rgb(25, 25, 29)');
        assert.equal(darkColors.ink, 'rgb(241, 240, 235)');
        assert.ok(darkColors.borderWidth >= 0.5 && darkColors.borderWidth <= 2);
        if (ctx.mode === 'selfcheck') {
          await page.click('[data-testid="theme-switch"]');
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        }
        return `switched light->dark lum=${darkAudit.bgLum.toFixed(3)} contrast=${darkAudit.contrast.toFixed(2)}`;
      });
    },
  },
  {
    id: 'FI-11-T1-03',
    feature: 'FI-11',
    tier: 1,
    title: 'All 5 hand-drawn empty-state SVG arts (review, works, day, fetching, allDone) render in Light & Dark',
    tags: ['empty-state', 'svg', 'line-art'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      const expectedArts = sketchbook.emptyArts.map((a) => a.id);

      if (ctx.mode === 'app') {
        for (const theme of ['light', 'dark']) {
          const emptySeed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: false });
          await openDomainBPage(ctx, { route: '/#/review', colorScheme: theme, seed: emptySeed }, async (page) => {
            await auditSketchbookPage(page, { theme, checkBackdrop: true, checkOverlap: true });
            await verifyEmptyStateArts(page, ['review'], { reducedMotion: false });
          });
          await openDomainBPage(ctx, { route: '/', colorScheme: theme, seed: emptySeed }, async (page) => {
            await auditSketchbookPage(page, { theme, checkBackdrop: true, checkOverlap: true });
            await verifyEmptyStateArts(page, ['day'], { reducedMotion: false });
          });
          await openDomainBPage(ctx, { route: '/#/accounts', colorScheme: theme, seed: emptySeed }, async (page) => {
            await verifyEmptyStateArts(page, ['works'], { reducedMotion: false });
          });

          const fetchingSeed = buildAppSeedFromDomainBWorkspace(sketchbook, {
            withAccounts: true,
            withWorks: false,
            slowRefreshDelayMs: 4000,
          });
          await openDomainBPage(ctx, { route: '/', colorScheme: theme, seed: fetchingSeed, useMockBridge: true }, async (page) => {
            await page.click('[data-testid="today-refresh-all-btn"]');
            await page.waitForSelector('[data-empty-art="fetching"]', { timeout: 5000 });
            await verifyEmptyStateArts(page, ['fetching'], { reducedMotion: false });
          });

          const allDoneSeed = buildAppSeedFromDomainBWorkspace(sketchbook, {
            withAccounts: true,
            withWorks: true,
            allReviewed: true,
          });
          await openDomainBPage(ctx, {
            route: '/#/review',
            colorScheme: theme,
            seed: allDoneSeed,
            localStorage: { 'inchwise.ui.reviewOnlyPending': 'true' },
          }, async (page) => {
            await page.waitForSelector('[data-empty-art="allDone"]', { timeout: 5000 });
            await verifyEmptyStateArts(page, ['allDone'], { reducedMotion: false });
          });
        }
        return '5 real SPA empty-state SVGs (review, works, day, fetching, allDone) verified in Light & Dark';
      }

      for (const theme of ['light', 'dark']) {
        await openDomainBPage(ctx, {
          route: '/',
          html: buildDesignSystemHtml({ theme, includeArts: true }),
          colorScheme: theme,
        }, async (page) => {
          await auditSketchbookPage(page, { theme, checkBackdrop: true, checkOverlap: true });
          const arts = await verifyEmptyStateArts(page, expectedArts, { reducedMotion: false });
          assert.equal(arts.length, 5);
        });
      }
      return `5 empty-state SVGs verified in Light & Dark`;
    },
  },
  {
    id: 'FI-11-T1-04',
    feature: 'FI-11',
    tier: 1,
    title: 'Sketchbook layout invariants: tabular-nums, zero container nesting, <= 1 primary CTA, >= 24px targets',
    tags: ['layout', 'tabular-nums', 'accessibility'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      const seed = ctx.mode === 'app'
        ? buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true })
        : null;

      return openDomainBPage(ctx, {
        route: '/',
        html: buildDesignSystemHtml({ theme: 'light', includeArts: true }),
        colorScheme: 'light',
        seed,
      }, async (page) => {
        const audit = await auditSketchbookPage(page, {
          theme: 'light',
          checkBackdrop: true,
          checkOverlap: true,
          allowedPrimaryMax: 1,
          requireTabular: true,
        });
        assert.ok(audit.statCount >= 2, 'Expected >= 2 tabular-nums stat elements');
        assert.equal(audit.borderedContainerNesting, 0);
        assert.ok(audit.primaryButtons <= 1);
        return `stats=${audit.statCount} nesting=${audit.borderedContainerNesting} primary=${audit.primaryButtons}`;
      });
    },
  },
  {
    id: 'FI-11-T1-05',
    feature: 'FI-11',
    tier: 1,
    title: '2-step BYOK Wizard happy path (Monid/TikHub/Skip comparison, live mock test-connection, optional Step 2 AI)',
    tags: ['wizard', 'byok', 'monid', 'deepseek'],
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
          const dialog = page.locator('[data-testid="byok-wizard-dialog"]');
          if (!(await dialog.evaluate((el) => el.hasAttribute('open')).catch(() => false))) {
            await page.click('[data-testid="goto-configure-key"]');
          }
          await dialog.waitFor({ state: 'visible' });
          const step1Text = await dialog.textContent();
          assert.ok(step1Text.includes('Monid') && step1Text.includes('TikHub') && step1Text.includes('暂不配密钥'));
          assert.ok(step1Text.includes('$0.002'));
          assert.ok((await page.locator('[data-testid="open-monid-url"]').count()) >= 1);
          assert.ok((await page.locator('[data-testid="open-tikhub-url"]').count()) >= 1);

          await page.click('[data-testid="gateway-option-monid"]');
          await page.getByLabel('Monid API Key').fill('monid_live_mock_placeholder_0001');
          await page.click('[data-testid="test-gateway-btn"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="gateway-test-feedback"]')?.textContent?.includes('18.75'));
          assert.equal(ctx.mocks.mocks.monid.requests.length >= 1, true, 'Real Monid mock must receive test-connection call');

          await page.click('[data-testid="wizard-next-step"]');
          await page.waitForSelector('[data-testid="test-ai-btn"]', { state: 'visible' });
          await page.getByLabel('Base URL').fill(ctx.mocks.baseUrls.deepseek);
          await page.getByLabel('模型名称（Model）').fill('deepseek-flash');
          await page.getByLabel('API Key').fill('sk-mock-placeholder-0001');

          const modelsRespPromise = page.waitForResponse(
            (res) => res.url().endsWith('/models') && res.request().method() === 'GET',
          );
          await page.click('[data-testid="test-ai-btn"]');
          const modelsResp = await modelsRespPromise;
          assert.equal(modelsResp.status(), 200, 'DeepSeek /models test-connection must return HTTP 200');
          const modelsJson = await modelsResp.json();
          assert.equal(Array.isArray(modelsJson.data) && modelsJson.data.length === 2, true, 'DeepSeek /models must return 2 mock models');
          await page.waitForFunction(() => document.querySelector('[data-testid="ai-test-feedback"]')?.textContent?.includes('模型数 2'));

          await page.click('[data-testid="wizard-complete"]');
          await page.waitForFunction(() => {
            const dlg = document.querySelector('[data-testid="byok-wizard-dialog"]');
            return !dlg || !dlg.hasAttribute('open');
          });
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          return '2-step BYOK wizard verified in real SPA with live Monid & DeepSeek mocks';
        });
      }

      return openDomainBPage(ctx, {
        route: '/',
        html: buildDesignSystemHtml({ theme: 'light', includeWizard: true, mockUrls: ctx.mocks.baseUrls }),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        const step1Text = await page.textContent('[data-testid="wizard-step-1"]');
        assert.ok(step1Text.includes('Monid') && step1Text.includes('TikHub') && step1Text.includes('暂不配密钥'));
        assert.ok(step1Text.includes('$0.002'));
        const links = await page.locator('[data-testid="wizard-step-1"] a').count();
        assert.ok(links >= 2, 'Wizard must provide official provider links');

        await page.click('[data-testid="wizard-test-ds"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="wizard-ds-result"]')?.textContent.includes('18.75'));
        assert.equal(ctx.mocks.mocks.monid.requests.length >= 1, true, 'Real Monid mock must receive test-connection call');

        await page.click('[data-testid="wizard-next"]');
        await page.waitForSelector('[data-testid="wizard-step-2"]:not([hidden])');
        const modelsRespPromise = page.waitForResponse(
          (res) => res.url().endsWith('/models') && res.request().method() === 'GET',
        );
        await page.click('[data-testid="wizard-test-ai"]');
        const modelsResp = await modelsRespPromise;
        assert.equal(modelsResp.status(), 200, 'DeepSeek /models test-connection must return HTTP 200');
        const modelsJson = await modelsResp.json();
        assert.equal(Array.isArray(modelsJson.data) && modelsJson.data.length === 2, true, 'DeepSeek /models must return 2 mock models');
        await page.waitForFunction(() => document.querySelector('[data-testid="wizard-ai-result"]')?.textContent.includes('模型数 2'));

        if (ctx.mode === 'selfcheck') {
          const chatRespPromise = page.waitForResponse(
            (res) => res.url().endsWith('/chat/completions') && res.request().method() === 'POST',
          );
          await page.click('[data-testid="wizard-probe-ai-chat"]');
          const chatResp = await chatRespPromise;
          assert.equal(chatResp.status(), 200, 'DeepSeek /chat/completions probe must return HTTP 200');
          assert.ok(
            ctx.mocks.mocks.deepseek.chatRequests.length >= 1,
            'Real DeepSeek mock must record /chat/completions request',
          );
        }

        await page.click('[data-testid="wizard-finish"]');
        await page.waitForSelector('[data-testid="wizard-done"]:not([hidden])');
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        return '2-step BYOK wizard verified with live Monid & DeepSeek mocks';
      });
    },
  },
  {
    id: 'FI-11-T1-06',
    feature: 'FI-11',
    tier: 1,
    title: 'In-place "去配置密钥…" guidance renders when unconfigured and triggers BYOK configuration',
    tags: ['byok', 'in-place-guidance'],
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
          seed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          const promptBtn = page.locator('[data-testid="goto-configure-key"]');
          assert.equal(await promptBtn.isVisible(), true);
          assert.ok((await promptBtn.textContent()).includes('去配置密钥'));
          await promptBtn.click();
          await page.waitForSelector('[data-testid="byok-wizard-dialog"][open]', { timeout: 5000 });
          return 'in-place configure-key prompt opens real ByokWizardModal';
        });
      }

      return openDomainBPage(ctx, {
        route: '/',
        html: buildDesignSystemHtml({ theme: 'light' }),
        colorScheme: 'light',
      }, async (page) => {
        const promptBtn = page.locator('[data-testid="goto-configure-key"]');
        assert.equal(await promptBtn.isVisible(), true);
        assert.ok((await promptBtn.textContent()).includes('去配置密钥'));
        await promptBtn.click();
        const st = await page.textContent('[data-testid="guidance-state"]');
        assert.equal(st, 'opened-byok-wizard');
        return 'in-place configure-key prompt verified';
      });
    },
  },
];
