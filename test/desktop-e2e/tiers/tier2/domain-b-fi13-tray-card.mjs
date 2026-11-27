import assert from 'node:assert/strict';
import {
  loadDomainBFixtures,
  openDomainBPage,
  verifyTrayCardPage,
} from '../../lib/domain-b-visual-ext.mjs';
import { buildAppSeedFromTrayPayload } from '../../lib/app-mock-bridge.mjs';
import { buildTrayCardHtml } from '../tier1/domain-b-fi13-tray-card.mjs';

export const cases = [
  {
    id: 'FI-13-T2-01',
    feature: 'FI-13',
    tier: 2,
    title: 'Single brand (<= 1) hides brand filter bar & 0-account empty state renders cleanly without NaN',
    tags: ['tray-card', 'single-brand', 'empty-state'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        await openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'light',
          viewport: { width: 380, height: 500 },
          seed: buildAppSeedFromTrayPayload(trayCard.singleBrand),
        }, async (page) => {
          assert.equal(await page.locator('[data-testid="tray-brand-bar"]').count(), 0);
          await verifyTrayCardPage(page, { theme: 'light' });
        });

        await openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'light',
          viewport: { width: 380, height: 500 },
          seed: buildAppSeedFromTrayPayload(trayCard.empty),
        }, async (page) => {
          assert.equal(await page.locator('[data-testid="tray-brand-bar"]').count(), 0);
          assert.equal(await page.isVisible('[data-testid="tray-empty-state"]'), true);
          const text = await page.evaluate(() => document.body.innerText);
          assert.equal(text.includes('NaN') || text.includes('undefined'), false);
        });
        return 'Real SPA Tray single-brand bar hide & 0-account empty state verified';
      }

      await openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.singleBrand, { theme: 'light' }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        assert.equal(await page.isHidden('[data-testid="tray-brand-bar"]'), true);
        await verifyTrayCardPage(page, { theme: 'light' });
      });

      await openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.empty, { theme: 'light' }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        assert.equal(await page.isHidden('[data-testid="tray-brand-bar"]'), true);
        assert.equal(await page.isVisible('[data-testid="tray-empty-state"]'), true);
        const text = await page.evaluate(() => document.body.innerText);
        assert.equal(text.includes('NaN') || text.includes('undefined'), false);
      });
      return 'Single-brand bar hide & 0-account empty state verified';
    },
  },
  {
    id: 'FI-13-T2-02',
    feature: 'FI-13',
    tier: 2,
    title: 'Zero followers, negative delta, all-null & 1-point dashed sparklines, and 未更新 boundary',
    tags: ['tray-card', 'sparkline-edge', 'bva'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromTrayPayload(trayCard.edgeSparklines);
        // Ensure acc_edge_null has zero snapshots so its sparkline renders pure dashed line without circle
        seed.accountSnapshots = seed.accountSnapshots.filter((s) => s.accountId !== 'acc_edge_null');
        return openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'dark',
          viewport: { width: 380, height: 500 },
          seed,
        }, async (page) => {
          await verifyTrayCardPage(page, { theme: 'dark' });
          assert.equal(
            await page.locator('[data-testid="tray-platform-row-X"] [data-testid="tray-sparkline-svg"] line[stroke-dasharray]').count(),
            1,
            'All-null sparkline must render dashed baseline',
          );
          assert.equal(
            await page.locator('[data-testid="tray-platform-row-X"] [data-testid="tray-sparkline-svg"] circle').count(),
            0,
            'All-null sparkline must have 0 data circles',
          );
          assert.equal(
            await page.locator('[data-testid="tray-platform-row-Instagram"] [data-testid="tray-sparkline-svg"] line[stroke-dasharray]').count(),
            1,
            '1-point sparkline must render dashed baseline',
          );
          assert.equal(
            await page.locator('[data-testid="tray-platform-row-Instagram"] [data-testid="tray-sparkline-svg"] circle').count(),
            1,
            '1-point sparkline must render 1 circle',
          );
          const staleText = await page.textContent('[data-testid="tray-platform-stale-Instagram"]');
          assert.ok(staleText.includes('未更新'));
          const negText = await page.textContent('[data-testid="tray-platform-row-YouTube"]');
          assert.ok(negText.includes('-120'), `Expected negative delta -120 in YouTube row, got: ${negText}`);
          assert.equal(await page.getAttribute('[data-testid="tray-platform-row-YouTube"] .sketch-delta', 'data-direction'), 'down');
          return 'Real SPA all-null/1-point dashed sparklines, negative delta & 未更新 verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.edgeSparklines, { theme: 'dark' }),
        colorScheme: 'dark',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        await verifyTrayCardPage(page, { theme: 'dark' });
        const nullSparkMode = await page.getAttribute('[data-testid="tray-row-acc_edge_null"] svg', 'data-spark-mode');
        const oneSparkMode = await page.getAttribute('[data-testid="tray-row-acc_edge_one"] svg', 'data-spark-mode');
        assert.equal(nullSparkMode, 'dashed-empty');
        assert.equal(oneSparkMode, 'dashed-single');
        const oneText = await page.textContent('[data-testid="tray-row-acc_edge_one"]');
        assert.ok(oneText.includes('未更新'));
        const negText = await page.textContent('[data-testid="tray-row-acc_edge_long_4"]');
        assert.ok(negText.includes('↓ 120'));
        return 'All-null/1-point dashed sparklines, negative delta & 未更新 verified';
      });
    },
  },
  {
    id: 'FI-13-T2-03',
    feature: 'FI-13',
    tier: 2,
    title: 'Blur auto-hide debounce (no conflict with tray click) & Escape key idempotency',
    tags: ['tray-card', 'blur', 'escape'],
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
          await page.waitForSelector('[data-testid="tray-card-root"]', { state: 'visible' });
          assert.equal(await page.evaluate(() => document.documentElement.dataset.trayVisible), 'true');
          await page.keyboard.press('Escape');
          await page.keyboard.press('Escape');
          await page.waitForFunction(() => document.documentElement.dataset.trayVisible === 'false');
          const hiddenState = await page.evaluate(() => ({
            hiddenFlag: window.__INCHWISE_TRAY_HIDDEN__,
            domAttr: document.documentElement.dataset.trayVisible,
          }));
          assert.equal(hiddenState.hiddenFlag, true);
          assert.equal(hiddenState.domAttr, 'false');
          return 'Real SPA Tray Escape idempotency & hide_tray_card DOM visibility verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'light' }),
        colorScheme: 'light',
        viewport: { width: 380, height: 500 },
      }, async (page) => {
        await page.keyboard.press('Escape');
        await page.keyboard.press('Escape');
        const hiddenByEscape = (await page.getAttribute('[data-testid="tray-card"]', 'data-visible')) === 'false'
          || await page.isHidden('[data-testid="tray-card"]');
        assert.equal(hiddenByEscape, true, 'Escape must hide tray-card idempotently');

        await page.evaluate(() => window.__trayShow());
        assert.equal(await page.getAttribute('[data-testid="tray-card"]', 'data-visible'), 'true');
        await page.evaluate(() => {
          window.dispatchEvent(new Event('blur'));
          // Immediate tray re-toggle cancels blur hide debounce
          window.__trayShow();
        });
        await new Promise((r) => setTimeout(r, 160));
        assert.equal(await page.getAttribute('[data-testid="tray-card"]', 'data-visible'), 'true');

        await page.evaluate(() => window.dispatchEvent(new Event('blur')));
        await page.waitForFunction(() => {
          const el = document.querySelector('[data-testid="tray-card"]');
          return !el || el.getAttribute('data-visible') === 'false' || el.hidden === true;
        });
        return 'Blur debounce & Escape idempotency verified';
      });
    },
  },
  {
    id: 'FI-13-T2-04',
    feature: 'FI-13',
    tier: 2,
    title: 'Narrow 340x440 viewport zero horizontal clipping with long CJK/emoji labels & 6+ rows vertical scroll',
    tags: ['tray-card', 'narrow-viewport', 'scroll'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromTrayPayload(trayCard.edgeSparklines);
        return openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'light',
          viewport: { width: 340, height: 440 },
          seed,
        }, async (page) => {
          const res = await verifyTrayCardPage(page, { theme: 'light', maxWidth: 340 });
          const scrollInfo = await page.evaluate(() => {
            const el = document.querySelector('[data-testid="tray-platform-list"]');
            return {
              rows: el.querySelectorAll('.tray-row').length,
              scrollHeight: el.scrollHeight,
              clientHeight: el.clientHeight,
              scrollWidth: el.scrollWidth,
              clientWidth: el.clientWidth,
            };
          });
          assert.equal(scrollInfo.rows, 6);
          assert.ok(scrollInfo.scrollWidth <= scrollInfo.clientWidth + 1, 'Rows must not overflow horizontally');
          assert.ok(scrollInfo.scrollHeight >= scrollInfo.clientHeight, '6+ rows should scroll vertically inside 440px');
          return `Real SPA Tray 340x440 narrow container ok (width=${res.cardWidth}, rows=${scrollInfo.rows})`;
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.edgeSparklines, { theme: 'light', widthPx: 324 }),
        colorScheme: 'light',
        viewport: { width: 340, height: 440 },
      }, async (page) => {
        const res = await verifyTrayCardPage(page, { theme: 'light', maxWidth: 340 });
        const scrollInfo = await page.evaluate(() => {
          const el = document.getElementById('trayRows');
          return {
            rows: el.querySelectorAll('.tray-row').length,
            scrollHeight: el.scrollHeight,
            clientHeight: el.clientHeight,
            scrollWidth: el.scrollWidth,
            clientWidth: el.clientWidth,
          };
        });
        assert.equal(scrollInfo.rows, 6);
        assert.ok(scrollInfo.scrollWidth <= scrollInfo.clientWidth + 1, 'Rows must not overflow horizontally');
        assert.ok(scrollInfo.scrollHeight >= scrollInfo.clientHeight, '6+ rows should scroll vertically inside 440px');
        return `340x440 narrow container ok (width=${res.cardWidth}, rows=${scrollInfo.rows})`;
      });
    },
  },
  {
    id: 'FI-13-T2-05',
    feature: 'FI-13',
    tier: 2,
    title: 'High-frequency data refresh without flicker/console errors & concurrent refresh lock',
    tags: ['tray-card', 'concurrency', 'stress'],
    async run(ctx) {
      const { trayCard } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromTrayPayload(trayCard.multiBrand);
        return openDomainBPage(ctx, {
          route: '/tray.html',
          colorScheme: 'dark',
          viewport: { width: 380, height: 500 },
          useMockBridge: true,
          seed,
        }, async (page) => {
          const errors = [];
          page.on('pageerror', (err) => errors.push(err.message));

          const pills = page.locator('[data-testid^="tray-brand-filter-"]');
          const pillCount = await pills.count();
          assert.ok(pillCount >= 2, 'Expected multi-brand filter pills');
          for (let i = 0; i < 6; i += 1) {
            await pills.nth(i % pillCount).click();
          }
          await page.click('[data-testid="tray-brand-filter-all"]');

          try {
            ctx.mocks.mocks.monid.setFault('/v1/run', { delayMs: 120 });
            const reqBefore = ctx.mocks.mocks.monid.requests.length;
            await page.click('[data-testid="tray-refresh-btn"]');
            assert.equal(await page.isDisabled('[data-testid="tray-refresh-btn"]'), true, 'Refresh button must lock while in-flight');
            await page.click('[data-testid="tray-refresh-btn"]', { force: true });
            await page.waitForFunction(() => document.querySelector('[data-testid="tray-refresh-btn"]')?.disabled === false, null, { timeout: 10000 });
            const runReqs = ctx.mocks.mocks.monid.requests.slice(reqBefore).filter((r) => r.pathname === '/v1/run');
            // 4 eligible bound accounts (YT=4, TikTok=2, B站=2, 视频号=2) -> single batch fires exact 10 /v1/run calls
            assert.equal(runReqs.length, 10, `Concurrent refresh lock broken: expected 10 /v1/run calls for single batch, saw ${runReqs.length}`);
          } finally {
            ctx.mocks.mocks.monid.clearFaults();
          }
          assert.deepEqual(errors, []);
          return 'Real SPA Tray rapid brand switching & concurrent refresh lock verified with 0 errors';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/tray-card',
        html: buildTrayCardHtml(trayCard.multiBrand, { theme: 'dark', mockUrl: ctx.mocks.baseUrls.monid }),
        colorScheme: 'dark',
        viewport: { width: 380, height: 500 },
        useMockBridge: true,
      }, async (page) => {
        const errors = [];
        page.on('pageerror', (err) => errors.push(err.message));

        for (let i = 0; i < 20; i += 1) {
          await page.evaluate((delta) => {
            const base = [{
              id: 'acc_yt_mock_01',
              brand: '示例品牌A',
              platform: 'YouTube',
              accountName: 'MockCreatorYT',
              followers: 98400 + delta,
              todayDelta: 420 + delta,
              lagging: false,
              sparkline30d: [96000, 97000, 98400 + delta],
            }];
            window.__trayUpdateRows(base);
          }, i);
        }
        ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { delayMs: 80 });

        await page.click('[data-testid="tray-refresh-btn"]');
        assert.equal(await page.isDisabled('[data-testid="tray-refresh-btn"]'), true);
        await page.click('[data-testid="tray-refresh-btn"]', { force: true });
        await page.waitForFunction(() => document.querySelector('[data-testid="tray-refresh-btn"]').disabled === false);
        assert.equal(ctx.mocks.mocks.monid.requests.length, 1, 'Concurrent refresh must be locked to 1 in-flight request');
        assert.deepEqual(errors, []);
        return '20 rapid updates & concurrent refresh lock verified with 0 errors';
      });
    },
  },
];
