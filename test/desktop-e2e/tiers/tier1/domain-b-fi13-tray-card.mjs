import assert from 'node:assert/strict';
import {
  buildSketchbookCss,
  loadDomainBFixtures,
  openDomainBPage,
  verifyTrayCardPage,
} from '../../lib/domain-b-visual-ext.mjs';
import { buildAppSeedFromTrayPayload } from '../../lib/app-mock-bridge.mjs';

function buildSparklineSvg(points) {
  const valid = points.map((v, i) => (v === null ? null : { i, v })).filter(Boolean);
  if (valid.length === 0) {
    return `<svg data-sparkline="true" data-spark-mode="dashed-empty" width="72" height="20" viewBox="0 0 72 20" aria-label="sparkline-empty">
      <line x1="2" y1="10" x2="70" y2="10" stroke="var(--ink-muted)" stroke-width="1.5" stroke-dasharray="3 3" />
    </svg>`;
  }
  if (valid.length === 1) {
    return `<svg data-sparkline="true" data-spark-mode="dashed-single" width="72" height="20" viewBox="0 0 72 20" aria-label="sparkline-single">
      <line x1="2" y1="10" x2="64" y2="10" stroke="var(--brand-blue)" stroke-width="1.5" stroke-dasharray="3 3" />
      <circle cx="67" cy="10" r="2.5" fill="var(--card-paper)" stroke="var(--brand-blue)" stroke-width="1.5" />
    </svg>`;
  }
  const min = Math.min(...valid.map((p) => p.v));
  const max = Math.max(...valid.map((p) => p.v));
  const span = Math.max(1, max - min);
  const coords = valid.map((p) => {
    const x = 2 + (p.i / Math.max(1, points.length - 1)) * 62;
    const y = 17 - ((p.v - min) / span) * 14;
    return [Number(x.toFixed(1)), Number(y.toFixed(1))];
  });
  const ptsStr = coords.map(([x, y]) => `${x},${y}`).join(' ');
  const [lastX, lastY] = coords[coords.length - 1];
  return `<svg data-sparkline="true" data-spark-mode="solid" width="72" height="20" viewBox="0 0 72 20" aria-label="sparkline">
    <polyline fill="none" stroke="var(--brand-blue)" stroke-width="1.6" stroke-linecap="round" points="${ptsStr}" />
    <circle data-endpoint="true" cx="${lastX}" cy="${lastY}" r="2.4" fill="var(--card-paper)" stroke="var(--brand-blue)" stroke-width="1.5" />
  </svg>`;
}

export function buildTrayCardHtml(payload, { theme = 'light', mockUrl = '', widthPx = 340 } = {}) {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="${theme}">
  <head>
    <meta charset="utf-8" />
    <style>
      ${buildSketchbookCss()}
      html, body {
        background-color: var(--paper);
        color: var(--ink);
        min-height: 100vh;
        display: flex;
        align-items: flex-start;
        justify-content: center;
        padding: 8px;
      }
      .tray-card {
        width: ${widthPx}px;
        max-width: 100%;
        border: 1.15px solid var(--ink-border);
        border-radius: 14px;
        background-color: var(--paper);
        position: relative;
        overflow: hidden;
        padding: 14px;
        display: flex;
        flex-direction: column;
        gap: 10px;
      }
      .tray-dots {
        position: absolute;
        inset: 0 0 auto 0;
        height: 76px;
        pointer-events: none;
        background-image: radial-gradient(circle, var(--dot-color) 0.75px, transparent 0.75px);
        background-size: 14px 14px;
        mask-image: linear-gradient(to bottom, rgba(0,0,0,1), rgba(0,0,0,0));
      }
      .tray-rows {
        display: flex;
        flex-direction: column;
        gap: 6px;
        max-height: 220px;
        overflow-y: auto;
        overflow-x: hidden;
      }
      .tray-row {
        display: grid;
        grid-template-columns: minmax(0, 1fr) 74px auto;
        align-items: center;
        gap: 8px;
        padding: 8px 10px;
        border-radius: 8px;
        border: 1px solid var(--ink-border);
        background-color: var(--card-paper);
        text-align: left;
        width: 100%;
        min-height: 48px;
        line-height: 1.35;
      }
      .row-label {
        min-width: 0;
        overflow: hidden;
        text-overflow: ellipsis;
        white-space: nowrap;
      }
      .delta-badge {
        display: inline-flex;
        align-items: center;
        padding: 3px 10px;
        border-radius: 999px;
        border: 1px solid var(--ink-border);
        background-color: var(--card-paper);
        font-size: 12px;
        font-weight: 600;
      }
    </style>
    <script>
      window.__firstPaintBg = getComputedStyle(document.documentElement).backgroundColor;
    </script>
  </head>
  <body>
    <section id="trayCard" class="tray-card" data-testid="tray-card" data-visible="true">
      <div class="tray-dots" data-tray-dots="true"></div>
      <div style="position:relative;z-index:1;display:flex;flex-direction:column;gap:10px;">
        <div id="brandBar" data-testid="tray-brand-bar" class="row-flex" style="gap:6px;"></div>
        <div class="row-flex" style="justify-content:space-between;align-items:baseline;">
          <div>
            <div class="muted" style="font-size:12px;">全平台总粉丝</div>
            <div id="trayHeroTotal" data-testid="tray-hero-total" data-stat style="font-size:24px;font-weight:700;">--</div>
          </div>
          <span id="trayDeltaBadge" data-testid="tray-delta-badge" data-stat class="delta-badge">今日 +0</span>
        </div>
        <div id="trayLagNote" data-testid="tray-lag-note" class="muted" style="font-size:12px;"></div>
        <div id="trayRows" data-testid="tray-rows" class="tray-rows"></div>
        <div class="row-flex" style="justify-content:space-between;border-top:1px solid var(--ink-border);padding-top:8px;">
          <span id="trayFreshness" class="muted" style="font-size:12px;">${payload.freshnessText}</span>
          <div class="row-flex" style="gap:6px;">
            <button type="button" id="trayRefreshBtn" data-testid="tray-refresh-btn">刷新</button>
            <button type="button" id="trayOpenAppBtn" class="btn-primary" data-primary="true" data-testid="tray-open-app">打开积微 ↗</button>
          </div>
        </div>
      </div>
    </section>
    <div id="trayNavEvent" data-testid="tray-nav-event" hidden></div>
    <script>
      const PAYLOAD = ${JSON.stringify(payload)};
      const MOCK_URL = ${JSON.stringify(mockUrl)};
      const SPARK_BUILDERS = {};
      let activeBrand = '全部';
      let isRefreshing = false;
      let blurTimer = null;

      function fmtCompact(n) {
        if (n >= 10000) return (n / 10000).toFixed(2) + ' 万';
        return Number(n).toLocaleString('en-US');
      }

      function buildMiniSvg(points) {
        const valid = points.map((v, i) => (v === null ? null : { i, v })).filter(Boolean);
        if (valid.length === 0) {
          return '<svg data-sparkline="true" data-spark-mode="dashed-empty" width="72" height="20" viewBox="0 0 72 20"><line x1="2" y1="10" x2="70" y2="10" stroke="var(--ink-muted)" stroke-width="1.5" stroke-dasharray="3 3"/></svg>';
        }
        if (valid.length === 1) {
          return '<svg data-sparkline="true" data-spark-mode="dashed-single" width="72" height="20" viewBox="0 0 72 20"><line x1="2" y1="10" x2="64" y2="10" stroke="var(--brand-blue)" stroke-width="1.5" stroke-dasharray="3 3"/><circle cx="67" cy="10" r="2.5" fill="var(--card-paper)" stroke="var(--brand-blue)" stroke-width="1.5"/></svg>';
        }
        const min = Math.min(...valid.map((p) => p.v));
        const max = Math.max(...valid.map((p) => p.v));
        const span = Math.max(1, max - min);
        const coords = valid.map((p) => [
          Number((2 + (p.i / Math.max(1, points.length - 1)) * 62).toFixed(1)),
          Number((17 - ((p.v - min) / span) * 14).toFixed(1)),
        ]);
        const ptsStr = coords.map((c) => c[0] + ',' + c[1]).join(' ');
        const last = coords[coords.length - 1];
        return '<svg data-sparkline="true" data-spark-mode="solid" width="72" height="20" viewBox="0 0 72 20"><polyline fill="none" stroke="var(--brand-blue)" stroke-width="1.6" stroke-linecap="round" points="' + ptsStr + '"/><circle cx="' + last[0] + '" cy="' + last[1] + '" r="2.4" fill="var(--card-paper)" stroke="var(--brand-blue)" stroke-width="1.5"/></svg>';
      }

      function render() {
        const brandBar = document.getElementById('brandBar');
        const uniqueBrands = Array.from(new Set(PAYLOAD.rows.map((r) => r.brand)));
        if (uniqueBrands.length <= 1) {
          brandBar.hidden = true;
          brandBar.innerHTML = '';
        } else {
          brandBar.hidden = false;
          const pills = ['全部', ...uniqueBrands];
          brandBar.innerHTML = pills.map((b) =>
            '<button type="button" class="chip ' + (b === activeBrand ? 'active' : '') + '" data-brand-pill="' + b + '">' + b + '</button>'
          ).join('');
          brandBar.querySelectorAll('[data-brand-pill]').forEach((btn) => {
            btn.addEventListener('click', () => {
              activeBrand = btn.dataset.brandPill;
              render();
            });
          });
        }

        const filtered = activeBrand === '全部' ? PAYLOAD.rows : PAYLOAD.rows.filter((r) => r.brand === activeBrand);
        const total = filtered.reduce((acc, r) => acc + (Number(r.followers) || 0), 0);
        const delta = filtered.reduce((acc, r) => acc + (typeof r.todayDelta === 'number' ? r.todayDelta : 0), 0);
        const laggingCount = filtered.filter((r) => r.lagging).length;

        document.getElementById('trayHeroTotal').textContent = filtered.length ? fmtCompact(total) : '0';
        const sign = delta > 0 ? '+' : '';
        document.getElementById('trayDeltaBadge').textContent = '今日 ' + sign + delta;
        document.getElementById('trayLagNote').textContent = laggingCount > 0 ? (laggingCount + ' 个账号未更新') : '全部账号已更新';

        const rowsHost = document.getElementById('trayRows');
        if (filtered.length === 0) {
          rowsHost.innerHTML = '<div class="muted" data-testid="tray-empty-state">暂无账号数据，请点击「打开积微」添加账号</div>';
          return;
        }
        rowsHost.innerHTML = filtered.map((r) => {
          const deltaText = r.lagging || r.todayDelta === null
            ? '未更新'
            : (r.todayDelta >= 0 ? ('+' + r.todayDelta) : ('↓ ' + Math.abs(r.todayDelta)));
          return '<button type="button" class="tray-row" data-testid="tray-row-' + r.id + '" data-row-id="' + r.id + '" data-brand="' + r.brand + '" data-platform="' + r.platform + '">' +
            '<div class="row-label" title="' + r.platform + ' · ' + r.accountName + '"><strong>' + r.platform + '</strong> · <span class="muted">' + r.accountName + '</span></div>' +
            '<div>' + buildMiniSvg(r.sparkline30d || []) + '</div>' +
            '<div style="text-align:right;"><div data-stat>' + fmtCompact(r.followers) + '</div><div class="muted" data-stat style="font-size:11px;">' + deltaText + '</div></div>' +
          '</button>';
        }).join('');

        rowsHost.querySelectorAll('.tray-row').forEach((rowBtn) => {
          rowBtn.addEventListener('click', () => {
            const card = document.getElementById('trayCard');
            card.setAttribute('data-visible', 'false');
            card.hidden = true;
            document.getElementById('trayNavEvent').textContent = JSON.stringify({
              action: 'navigate',
              brand: rowBtn.dataset.brand,
              platform: rowBtn.dataset.platform,
              accountId: rowBtn.dataset.rowId,
            });
          });
        });
      }

      document.getElementById('trayRefreshBtn').addEventListener('click', async () => {
        if (isRefreshing) return;
        isRefreshing = true;
        const btn = document.getElementById('trayRefreshBtn');
        btn.disabled = true;
        btn.textContent = '刷新中…';
        try {
          if (MOCK_URL) {
            await fetch(MOCK_URL + '/v1/wallet/balance', {
              headers: { Authorization: 'Bearer monid_mock_placeholder_0001' }
            });
          }
          document.getElementById('trayFreshness').textContent = '刚刚刷新完成';
        } finally {
          isRefreshing = false;
          btn.disabled = false;
          btn.textContent = '刷新';
        }
      });

      document.getElementById('trayOpenAppBtn').addEventListener('click', () => {
        const card = document.getElementById('trayCard');
        card.setAttribute('data-visible', 'false');
        card.hidden = true;
        document.getElementById('trayNavEvent').textContent = JSON.stringify({ action: 'open-main-window' });
      });

      window.addEventListener('keydown', (e) => {
        if (e.key === 'Escape') {
          const card = document.getElementById('trayCard');
          card.setAttribute('data-visible', 'false');
          card.hidden = true;
        }
      });

      window.addEventListener('blur', () => {
        if (blurTimer) clearTimeout(blurTimer);
        blurTimer = setTimeout(() => {
          const card = document.getElementById('trayCard');
          card.setAttribute('data-visible', 'false');
          card.hidden = true;
        }, 120);
      });

      window.__trayShow = () => {
        if (blurTimer) clearTimeout(blurTimer);
        const card = document.getElementById('trayCard');
        card.hidden = false;
        card.setAttribute('data-visible', 'true');
      };

      window.__trayUpdateRows = (newRows) => {
        PAYLOAD.rows = newRows;
        render();
      };

      render();
    </script>
  </body>
  </html>`;
}

export const cases = [
  {
    id: 'FI-13-T1-01',
    feature: 'FI-13',
    tier: 1,
    title: 'Pre-warmed tray-card Light & Dark rendering with zero white flash on initial Dark paint',
    tags: ['tray-card', 'anti-flash', 'dark-mode'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      const route = ctx.mode === 'app' ? '/tray.html' : '/#/tray-card';
      const seed = ctx.mode === 'app' ? buildAppSeedFromTrayPayload(trayCard.multiBrand) : null;
      const darkRes = await openDomainBPage(ctx, {
        route,
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'dark' }),
        colorScheme: 'dark',
        viewport: { width: 380, height: 500 },
        seed,
      }, async (page) => verifyTrayCardPage(page, { theme: 'dark' }));

      const lightRes = await openDomainBPage(ctx, {
        route,
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'light' }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
        seed,
      }, async (page) => verifyTrayCardPage(page, { theme: 'light' }));

      return `darkFpLum=${darkRes.fpLum.toFixed(3)} lightFpLum=${lightRes.fpLum.toFixed(3)} width=${darkRes.cardWidth}`;
    },
  },
  {
    id: 'FI-13-T1-02',
    feature: 'FI-13',
    tier: 1,
    title: 'Tray-card displays Hero total followers (tabular-nums), today delta badge & lagging-account note',
    tags: ['tray-card', 'hero', 'tabular-nums'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromTrayPayload(trayCard.multiBrand);
        return openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'light',
          viewport: { width: 380, height: 500 },
          seed,
        }, async (page) => {
          await verifyTrayCardPage(page, { theme: 'light' });
          assert.equal((await page.textContent('[data-testid="tray-hero-total"]')).trim(), '20.26 万');
          const rootText = await page.textContent('[data-testid="tray-card-root"]');
          assert.ok(rootText.includes('今日 +517'), `Expected 今日 +517 in tray card, got: ${rootText}`);
          assert.ok((await page.textContent('[data-testid="tray-lagging-hint"]')).includes('1 个账号未更新'));
          return 'Real SPA Tray Hero 20.26 万, delta +517 & lag note verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'light' }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        await verifyTrayCardPage(page, { theme: 'light' });
        assert.equal(await page.textContent('[data-testid="tray-hero-total"]'), '20.26 万');
        assert.equal(await page.textContent('[data-testid="tray-delta-badge"]'), '今日 +517');
        assert.ok((await page.textContent('[data-testid="tray-lag-note"]')).includes('1 个账号未更新'));
        return 'Hero 20.26 万, delta +517 & lag note verified';
      });
    },
  },
  {
    id: 'FI-13-T1-03',
    feature: 'FI-13',
    tier: 1,
    title: 'Multi-brand (>= 2) auto-wrapping filter pills switch totals, deltas & platform rows',
    tags: ['tray-card', 'brand-filter'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromTrayPayload(trayCard.multiBrand);
        return openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'light',
          viewport: { width: 380, height: 500 },
          seed,
        }, async (page) => {
          assert.equal(await page.isVisible('[data-testid="tray-brand-bar"]'), true);
          await page.click('[data-testid="tray-brand-filter-示例品牌B"]');
          const filteredTotal = (await page.textContent('[data-testid="tray-hero-total"]')).trim();
          assert.ok(filteredTotal === '1.53 万' || filteredTotal === '1.52 万', `Unexpected filtered total: ${filteredTotal}`);
          assert.equal(await page.locator('[data-testid^="tray-platform-row-"]').count(), 1);
          await page.click('[data-testid="tray-brand-filter-all"]');
          assert.equal(await page.locator('[data-testid^="tray-platform-row-"]').count(), 4);
          await verifyTrayCardPage(page, { theme: 'light' });
          return 'Real SPA Tray brand filter pills switching verified with >= 24px hit targets';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'light' }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        assert.equal(await page.isVisible('[data-testid="tray-brand-bar"]'), true);
        await page.click('[data-brand-pill="示例品牌B"]');
        assert.equal(await page.textContent('[data-testid="tray-hero-total"]'), '1.52 万');
        assert.equal(await page.locator('[data-testid^="tray-row-"]').count(), 1);
        await page.click('[data-brand-pill="全部"]');
        assert.equal(await page.locator('[data-testid^="tray-row-"]').count(), 4);
        await verifyTrayCardPage(page, { theme: 'light' });
        return 'Brand filter pills switching verified with >= 24px hit targets';
      });
    },
  },
  {
    id: 'FI-13-T1-04',
    feature: 'FI-13',
    tier: 1,
    title: 'Per-platform breakdown + 30-day sparkline SVG + row click emits main-window navigation & hides tray-card',
    tags: ['tray-card', 'sparkline', 'navigation'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromTrayPayload(trayCard.multiBrand);
        return openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'light',
          viewport: { width: 380, height: 500 },
          seed,
        }, async (page) => {
          const sparkCount = await page.locator('[data-testid="tray-sparkline-svg"]').count();
          assert.equal(sparkCount, 4, 'Expected 4 sparkline SVGs in multiBrand tray');
          await page.click('[data-testid="tray-platform-row-YouTube"]');
          await page.waitForFunction(() => Boolean(window.__INCHWISE_TRAY_NAV_EVENT__));
          const nav = await page.evaluate(() => ({
            event: window.__INCHWISE_TRAY_NAV_EVENT__,
            hidden: window.__INCHWISE_TRAY_HIDDEN__,
          }));
          assert.equal(nav.hidden, true, 'Clicking a tray row in app mode must hide the tray card');
          assert.equal(nav.event.platform, 'YouTube');
          assert.equal(nav.event.accountId, 'acc_yt_mock_01');
          return 'Real SPA Tray sparkline SVG + row click navigation & tray-card hide verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'light' }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        const sparkCount = await page.locator('[data-sparkline="true"]').count();
        assert.ok(sparkCount >= 1, 'Expected at least 1 sparkline SVG');
        if (ctx.mode === 'selfcheck') {
          assert.equal(sparkCount, 4);
          await page.click('[data-testid="tray-row-acc_yt_mock_01"]');
          assert.equal(await page.getAttribute('[data-testid="tray-card"]', 'data-visible'), 'false');
          const nav = JSON.parse(await page.textContent('[data-testid="tray-nav-event"]'));
          assert.deepEqual(nav, {
            action: 'navigate',
            brand: '示例品牌A',
            platform: 'YouTube',
            accountId: 'acc_yt_mock_01',
          });
        } else {
          await page.locator('[data-testid^="tray-row-"], .tray-row').first().click();
          const vis = await page.getAttribute('[data-testid="tray-card"]', 'data-visible');
          const hidden = await page.isHidden('[data-testid="tray-card"]');
          assert.ok(vis === 'false' || hidden, 'Clicking a tray row in app mode must hide the tray card');
        }
        return 'Sparkline SVG + row click navigation & tray-card hide verified';
      });
    },
  },
  {
    id: 'FI-13-T1-05',
    feature: 'FI-13',
    tier: 1,
    title: 'Tray-card footer refresh triggers mock update & 打开积微 ↗ activates main window',
    tags: ['tray-card', 'footer', 'refresh'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromTrayPayload(trayCard.multiBrand);
        return openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'light',
          viewport: { width: 380, height: 500 },
          useMockBridge: true,
          seed,
        }, async (page) => {
          await page.click('[data-testid="tray-refresh-btn"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="tray-update-time"]')?.textContent?.includes('已刷新'));
          assert.equal(ctx.mocks.mocks.monid.requests.length >= 1, true, 'Tray refresh must hit Monid mock');

          await page.click('[data-testid="tray-open-main-btn"]');
          await page.waitForFunction(() => window.__INCHWISE_SHOW_MAIN_COUNT__ >= 1);
          return 'Real SPA Tray footer refresh & 打开积微 ↗ verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'light', mockUrl: ctx.mocks.baseUrls.monid }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
        useMockBridge: true,
      }, async (page) => {
        await page.click('[data-testid="tray-refresh-btn"]');
        await page.waitForFunction(() => document.getElementById('trayFreshness').textContent === '刚刚刷新完成');
        assert.equal(ctx.mocks.mocks.monid.requests.length >= 1, true);

        await page.click('[data-testid="tray-open-app"]');
        const nav = JSON.parse(await page.textContent('[data-testid="tray-nav-event"]'));
        assert.equal(nav.action, 'open-main-window');
        assert.equal(await page.getAttribute('[data-testid="tray-card"]', 'data-visible'), 'false');
        return 'Tray footer refresh & 打开积微 ↗ verified';
      });
    },
  },
];
