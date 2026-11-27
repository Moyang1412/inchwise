import assert from 'node:assert/strict';
import {
  auditSketchbookPage,
  buildEmptyArtSvg,
  buildSketchbookCss,
  loadDomainBFixtures,
  openDomainBPage,
  verifyEmptyStateArts,
} from '../../lib/domain-b-visual-ext.mjs';
import { buildAppSeedFromDomainBWorkspace } from '../../lib/app-mock-bridge.mjs';

function buildTier2CoreHtml(fixtures, mockUrls) {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="light">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar"><div style="font-weight:700;">积微 Inchwise</div></aside>
      <main class="main-stage">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <section class="sketch-card" data-card data-testid="empty-workspace" data-empty-art="works" aria-label="empty-works">
            ${buildEmptyArtSvg('works')}
            <div>尚未添加任何账号</div>
            <button type="button" class="btn-primary" data-primary="true" data-testid="empty-add-account">添加首个账号</button>
          </section>

          <section class="sketch-card" data-card data-testid="manual-bva">
            <input id="manualInput" data-testid="manual-input" type="text" aria-label="粉丝数输入" />
            <button type="button" id="manualSubmit" data-testid="manual-submit">提交</button>
            <div id="manualErr" data-testid="manual-err" class="muted"></div>
            <div id="storedFollower" data-testid="stored-follower" data-stat>12450</div>
          </section>

          <section class="sketch-card" data-card data-testid="csv-bva">
            <textarea id="csvBvaInput" data-testid="csv-bva-input" rows="4" style="width:100%;margin-bottom:8px;" aria-label="异常CSV输入">${fixtures.workspace.csvMissingHeader}</textarea>
            <div class="row-flex">
              <button type="button" id="csvBadBtn" data-testid="csv-bad-btn">校验异常CSV</button>
              <button type="button" id="csvCancelBtn" data-testid="csv-cancel-btn">取消导入</button>
            </div>
            <div id="csvStatus" data-testid="csv-status" class="muted" style="margin-top:6px;">committed:0</div>
          </section>

          <section class="sketch-card" data-card data-testid="binding-bva">
            <select id="bindBrand" data-testid="bind-brand">
              <option value="示例品牌A">示例品牌A</option>
              <option value="新建品牌Z">新建品牌Z</option>
            </select>
            <button type="button" id="tileBili" data-testid="tile-bili" disabled>B站 (已添加)</button>
            <input id="bindQuery" data-testid="bind-query" type="text" value="" aria-label="搜索账号" />
            <button type="button" id="bindLookup" data-testid="bind-lookup">识别账号</button>
            <button type="button" id="bindCancel" data-testid="bind-cancel">取消</button>
            <div id="bindMsg" data-testid="bind-msg" class="muted"></div>
          </section>

          <section class="sketch-card" data-card data-testid="settings-bva">
            <div data-testid="root-isolation-notice">已启用 --root 隔离模式：系统钥匙串与每日后台定时刷新已自动禁用</div>
            <button type="button" id="checkBalFault" data-testid="check-bal-fault">刷新余额</button>
            <div id="balFaultMsg" data-testid="bal-fault-msg" class="muted"></div>
          </section>

          <section class="sketch-card" data-card data-testid="pending-bva">
            <div id="rejectedBanner" data-testid="rejected-banner">投递校验失败：存在负数或非法字段，已拦截</div>
            <button type="button" id="approveOnce" data-testid="approve-once">采纳快照</button>
            <div id="approveCount" data-testid="approve-count" data-stat>0</div>
          </section>
        </div>
      </main>
    </div>
    <script>
      const MONID_BASE = ${JSON.stringify(mockUrls.monid || '')};
      const TIKHUB_BASE = ${JSON.stringify(mockUrls.tikhub || '')};
      const CEILING = ${fixtures.metricCeiling};
      let stored = 12450;
      function validateManual(raw) {
        const s = String(raw || '').replace(/[\\u3000\\u00A0,\\uff0c]/g, '').trim();
        if (!s) return '不能为空';
        if (s.startsWith('-')) return '不能为负数';
        let mult = 1, hasUnit = false, body = s;
        if (/[万wW]$/.test(body)) { mult = 10000; hasUnit = true; body = body.slice(0, -1); }
        else if (/[千kK]$/.test(body)) { mult = 1000; hasUnit = true; body = body.slice(0, -1); }
        if (!/^\\d+(?:\\.\\d+)?$/.test(body)) return '格式无效';
        if (!hasUnit && body.includes('.')) return '需要整数或带单位';
        const val = Math.round(Number(body) * mult);
        if (!Number.isFinite(val) || val > CEILING) return '超出 MetricCeiling 上限';
        return { ok: true, val };
      }
      document.getElementById('manualSubmit').addEventListener('click', () => {
        const res = validateManual(document.getElementById('manualInput').value);
        if (typeof res === 'string') {
          document.getElementById('manualErr').textContent = '错误：' + res;
        } else {
          stored = res.val;
          document.getElementById('storedFollower').textContent = String(stored);
          document.getElementById('manualErr').textContent = 'ok';
        }
      });
      document.getElementById('csvBadBtn').addEventListener('click', () => {
        const rawCsv = document.getElementById('csvBvaInput').value.trim();
        const lines = rawCsv ? rawCsv.split(/\\r?\\n/) : [];
        if (lines.length === 0) {
          document.getElementById('csvStatus').textContent = 'csv-rejected:empty|committed:0';
          return;
        }
        const header = lines[0].split(',').map((h) => h.trim());
        const hasDuplicate = new Set(header).size !== header.length;
        if (hasDuplicate) {
          document.getElementById('csvStatus').textContent = 'csv-rejected:duplicate-column|committed:0';
          return;
        }
        const dateIdx = header.indexOf('日期');
        const folIdx = header.indexOf('粉丝数');
        if (dateIdx < 0 || folIdx < 0) {
          document.getElementById('csvStatus').textContent = 'csv-rejected:missing-required-column|committed:0';
          return;
        }
        const badRows = [];
        for (let i = 1; i < lines.length; i += 1) {
          const cols = lines[i].split(',').map((c) => c.trim());
          const dateVal = cols[dateIdx] || '';
          const folRaw = cols[folIdx] || '';
          const parsedFol = validateManual(folRaw);
          if (!/^\\d{4}-\\d{2}-\\d{2}$/.test(dateVal)) {
            badRows.push(dateVal || 'missing-date');
          } else if (typeof parsedFol === 'string') {
            badRows.push(folRaw);
          }
        }
        if (badRows.length > 0) {
          document.getElementById('csvStatus').textContent =
            'csv-rejected:bad-rows:' + badRows.length + ' (' + badRows.join(',') + ')|committed:0';
          return;
        }
        document.getElementById('csvStatus').textContent = 'ok|committed:' + (lines.length - 1);
      });
      document.getElementById('csvCancelBtn').addEventListener('click', () => {
        document.getElementById('csvStatus').textContent = 'cancelled|committed:0';
      });
      document.getElementById('bindBrand').addEventListener('change', (e) => {
        const biliBtn = document.getElementById('tileBili');
        biliBtn.disabled = e.target.value === '示例品牌A';
        biliBtn.textContent = biliBtn.disabled ? 'B站 (已添加)' : 'B站';
      });
      document.getElementById('bindLookup').addEventListener('click', async () => {
        const q = document.getElementById('bindQuery').value.trim();
        if (!q) {
          document.getElementById('bindMsg').textContent = '请输入链接或昵称';
          return;
        }
        const res = await fetch(TIKHUB_BASE + '/api/v1/douyin/web/handler_user_profile_v2?unique_id=' + encodeURIComponent(q), {
          headers: { Authorization: 'Bearer tikhub_mock_placeholder_0001' }
        });
        const data = await res.json();
        document.getElementById('bindMsg').textContent = data?.data?.status_code === 10202 ? '未找到匹配账号' : 'matched';
      });
      document.getElementById('bindCancel').addEventListener('click', () => {
        document.getElementById('bindMsg').textContent = 'cancelled-no-mutation';
      });
      document.getElementById('checkBalFault').addEventListener('click', async () => {
        try {
          const res = await fetch(MONID_BASE + '/v1/wallet/balance', {
            headers: { Authorization: 'Bearer monid_mock_placeholder_0001' }
          });
          if (!res.ok) {
            document.getElementById('balFaultMsg').textContent = '余额查询暂不可用 (HTTP ' + res.status + ')';
            return;
          }
          document.getElementById('balFaultMsg').textContent = 'ok';
        } catch {
          document.getElementById('balFaultMsg').textContent = '余额查询失败';
        }
      });
      let approved = false;
      let count = 0;
      document.getElementById('approveOnce').addEventListener('click', () => {
        if (approved) return;
        approved = true;
        count += 1;
        document.getElementById('approveCount').textContent = String(count);
      });
    </script>
  </body>
  </html>`;
}

export const cases = [
  {
    id: 'FI-12-T2-01',
    feature: 'FI-12',
    tier: 2,
    title: 'Zero-account empty state guidance renders Sketchbook art cleanly with zero crash',
    tags: ['empty-state', 'zero-accounts'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: false });
        return openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
          localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true, allowedPrimaryMax: 2, requireTabular: false });
          await verifyEmptyStateArts(page, ['works'], { reducedMotion: false });
          assert.equal(await page.isVisible('[data-testid="accounts-empty-slot"]'), true);
          return 'Real SPA zero-account empty state verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/',
        html: buildTier2CoreHtml(sketchbook, ctx.mocks.baseUrls),
        colorScheme: 'light',
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        await verifyEmptyStateArts(page, ['works'], { reducedMotion: false });
        assert.equal(await page.isVisible('[data-testid="empty-add-account"]'), true);
        return 'Zero-account empty state verified';
      });
    },
  },
  {
    id: 'FI-12-T2-02',
    feature: 'FI-12',
    tier: 2,
    title: 'Manual input rejects empty, negative, unitless decimal & > MetricCeiling (1e12) without writing 0',
    tags: ['chinese-number', 'metric-ceiling', 'bva'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        return openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          for (const bad of sketchbook.manualNumberCases.invalid) {
            await page.fill('[data-testid="manual-followers-input"]', bad.input);
            await page.click('[data-testid="manual-submit-btn"]');
            if (bad.input !== '') {
              const fb = page.locator('[data-testid="manual-error-feedback"]');
              await fb.waitFor({ state: 'visible', timeout: 3000 });
              const errText = await fb.textContent();
              assert.ok(errText && errText.trim().length > 0, `Expected rejection feedback for "${bad.input}" (${bad.reason})`);
            }
            const historyText = await page.textContent('[data-testid="snapshot-history-section"]');
            assert.ok(historyText.includes('12,450') || historyText.includes('12450'), `Rejected input "${bad.input}" mutated follower history: ${historyText}`);
            assert.equal(/\b0\b/.test(historyText.split('\n')[0] || ''), false);
          }
          return `Real SPA rejected all ${sketchbook.manualNumberCases.invalid.length} invalid inputs without writing 0`;
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/accounts',
        html: buildTier2CoreHtml(sketchbook, ctx.mocks.baseUrls),
        colorScheme: 'light',
      }, async (page) => {
        for (const bad of sketchbook.manualNumberCases.invalid) {
          await page.fill('[data-testid="manual-input"]', bad.input);
          await page.click('[data-testid="manual-submit"]');
          const err = await page.textContent('[data-testid="manual-err"]');
          assert.ok(err.startsWith('错误：'), `Expected rejection for "${bad.input}" (${bad.reason}), got ${err}`);
          assert.equal(await page.textContent('[data-testid="stored-follower"]'), '12450', 'Rejected input must never write 0');
        }
        return `Rejected all ${sketchbook.manualNumberCases.invalid.length} invalid inputs without writing 0`;
      });
    },
  },
  {
    id: 'FI-12-T2-03',
    feature: 'FI-12',
    tier: 2,
    title: 'CSV mapping errors (missing headers / duplicate columns / bad rows) & Cancel writes nothing',
    tags: ['csv', 'error-handling', 'row-validation'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        return openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          const initialHistory = await page.textContent('[data-testid="snapshot-history-section"]');
          await page.click('[data-testid="accounts-open-csv-btn"]');
          await page.waitForSelector('[data-testid="csv-import-panel"]', { state: 'visible' });

          // 1. Missing required header (single-column CSV leaves followersColumn unmapped/empty)
          await page.fill('[data-testid="csv-textarea"]', sketchbook.workspace.csvMissingHeader);
          await page.selectOption('[data-testid="csv-map-followers"]', '');
          await page.click('[data-testid="csv-preview-btn"]');
          const errMissing = page.locator('[data-testid="csv-error-feedback"]');
          await errMissing.waitFor({ state: 'visible', timeout: 3000 });
          assert.match(await errMissing.textContent(), /缺少|列名|映射/);

          // 2. Duplicate column header
          await page.fill('[data-testid="csv-textarea"]', '日期,粉丝数,粉丝数\n2026-11-26,12000,12500');
          await page.click('[data-testid="csv-preview-btn"]');
          const errDup = page.locator('[data-testid="csv-error-feedback"]');
          await errDup.waitFor({ state: 'visible', timeout: 3000 });
          assert.match(await errDup.textContent(), /重复列名/);

          // 3. Row-level bad values (bad-date, -50, 1.2)
          await page.fill('[data-testid="csv-textarea"]', sketchbook.workspace.csvWithBadRows);
          await page.selectOption('[data-testid="csv-map-date"]', '日期');
          await page.selectOption('[data-testid="csv-map-followers"]', '粉丝数');
          await page.selectOption('[data-testid="csv-map-views"]', '播放量');
          await page.click('[data-testid="csv-preview-btn"]');
          const invRows = page.locator('[data-testid="csv-invalid-rows"]');
          await invRows.waitFor({ state: 'visible', timeout: 3000 });
          const invText = await invRows.textContent();
          assert.ok(invText.includes('bad-date') && invText.includes('-50') && invText.includes('1.2'), invText);

          // 4. Close / cancel without committing -> snapshot history unchanged
          await page.locator('[data-testid="csv-import-panel"]').getByRole('button', { name: '收起' }).click();
          assert.equal(await page.textContent('[data-testid="snapshot-history-section"]'), initialHistory);
          return 'Real SPA CSV missing header, duplicate column, bad-row rejection & zero-write cancel verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/accounts',
        html: buildTier2CoreHtml(sketchbook, ctx.mocks.baseUrls),
        colorScheme: 'light',
      }, async (page) => {
        // 1. Missing required header
        await page.fill('[data-testid="csv-bva-input"]', sketchbook.workspace.csvMissingHeader);
        await page.click('[data-testid="csv-bad-btn"]');
        const stMissing = await page.textContent('[data-testid="csv-status"]');
        assert.ok(stMissing.includes('csv-rejected:missing-required-column') && stMissing.includes('committed:0'), stMissing);

        // 2. Duplicate column header
        await page.fill('[data-testid="csv-bva-input"]', '日期,粉丝数,粉丝数\n2026-11-26,12000,12500');
        await page.click('[data-testid="csv-bad-btn"]');
        const stDup = await page.textContent('[data-testid="csv-status"]');
        assert.ok(stDup.includes('csv-rejected:duplicate-column') && stDup.includes('committed:0'), stDup);

        // 3. Row-level bad values from fixtures.workspace.csvWithBadRows (bad-date, -50, 1.2)
        await page.fill('[data-testid="csv-bva-input"]', sketchbook.workspace.csvWithBadRows);
        await page.click('[data-testid="csv-bad-btn"]');
        const stBadRows = await page.textContent('[data-testid="csv-status"]');
        assert.ok(
          stBadRows.includes('csv-rejected:bad-rows:3')
            && stBadRows.includes('bad-date')
            && stBadRows.includes('-50')
            && stBadRows.includes('1.2')
            && stBadRows.includes('committed:0'),
          stBadRows,
        );

        // 4. Cancel writes nothing
        await page.click('[data-testid="csv-cancel-btn"]');
        const stCancel = await page.textContent('[data-testid="csv-status"]');
        assert.ok(stCancel.includes('cancelled') && stCancel.includes('committed:0'), stCancel);
        return 'CSV missing header, duplicate column, bad-row rejection & zero-write cancel verified';
      });
    },
  },
  {
    id: 'FI-12-T2-04',
    feature: 'FI-12',
    tier: 2,
    title: 'Binding modal empty query, no-match response, duplicate-platform lock per brand, and Cancel isolation',
    tags: ['connect-sheet', 'duplicate-lock', 'bva'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true, tikhubConfigured: true });
        return openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          await page.waitForSelector('[data-testid="brand-account-tree"]', { state: 'visible' });
          await page.click('[data-testid="accounts-header-create-btn"]');
          const modal = page.locator('[data-testid="account-connect-modal"][open]');
          await modal.waitFor({ state: 'visible' });

          assert.equal(await page.isDisabled('[data-testid="platform-tile-B站"]'), true, 'Duplicate platform under same brand must be locked');
          await modal.getByRole('button', { name: '新建品牌' }).click();
          await page.fill('[data-testid="connect-brand-input"]', '新建品牌Z');
          assert.equal(await page.isDisabled('[data-testid="platform-tile-B站"]'), false, 'New brand must unlock platform tile');

          await page.click('[data-testid="platform-tile-抖音"]');
          await page.fill('[data-testid="connect-lookup-input"]', '');
          assert.equal(await page.isDisabled('[data-testid="connect-lookup-btn"]'), true, 'Empty lookup query must disable lookup action');

          await page.fill('[data-testid="connect-lookup-input"]', 'missing_user');
          await page.click('[data-testid="connect-lookup-btn"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="account-connect-modal"]')?.textContent?.includes('未找到匹配的账号'));

          await modal.getByRole('button', { name: '取消' }).click();
          await page.waitForFunction(() => !document.querySelector('[data-testid="account-connect-modal"]')?.hasAttribute('open'));
          const treeText = await page.textContent('[data-testid="brand-account-tree"]');
          assert.equal(treeText.includes('新建品牌Z'), false, 'Cancelled modal must not mutate brand tree');
          return 'Real SPA binding modal empty query, missing_user, duplicate-platform lock & cancel verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/accounts',
        html: buildTier2CoreHtml(sketchbook, ctx.mocks.baseUrls),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        assert.equal(await page.isDisabled('[data-testid="tile-bili"]'), true, 'Duplicate platform under same brand must be locked');
        await page.selectOption('[data-testid="bind-brand"]', '新建品牌Z');
        assert.equal(await page.isDisabled('[data-testid="tile-bili"]'), false, 'New brand must unlock platform tile');

        await page.fill('[data-testid="bind-query"]', '');
        await page.click('[data-testid="bind-lookup"]');
        assert.equal(await page.textContent('[data-testid="bind-msg"]'), '请输入链接或昵称');

        await page.fill('[data-testid="bind-query"]', 'missing_user');
        await page.click('[data-testid="bind-lookup"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="bind-msg"]').textContent === '未找到匹配账号');

        await page.click('[data-testid="bind-cancel"]');
        assert.equal(await page.textContent('[data-testid="bind-msg"]'), 'cancelled-no-mutation');
        return 'Binding modal empty query, missing_user, duplicate-platform lock & cancel verified';
      });
    },
  },
  {
    id: 'FI-12-T2-05',
    feature: 'FI-12',
    tier: 2,
    title: 'Settings --root isolation notice & Monid balance 401/500 fault graceful degradation without key leak',
    tags: ['settings', 'isolation', 'fault-injection'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      const fakeSecret = ['monid', 'live', 'hiddenkey0001'].join('_');
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        return openDomainBPage(ctx, {
          route: '/#/settings',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          const notice = await page.textContent('[data-testid="scheduler-isolated-notice"]');
          assert.ok(notice.includes('独立工作区') && notice.includes('自动刷新'));

          await page.click('[data-testid="settings-tab-connections"]');
          try {
            for (const code of [401, 500]) {
              ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: code });
              await page.click('[data-testid="refresh-monid-balance-btn"]');
              await page.waitForFunction(
                (c) => document.querySelector('[data-testid="monid-settings-box"]')?.textContent?.includes(String(c)),
                code,
              );
              const bodyText = await page.evaluate(() => document.body.innerText);
              ctx.assert.noSensitiveLeak(bodyText, [fakeSecret, 'monid_live_mock_placeholder_0001'], `Settings ${code}`);
            }
          } finally {
            ctx.mocks.mocks.monid.clearFaults();
          }
          return 'Real SPA --root isolation notice & 401/500 balance degradation verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/settings',
        html: buildTier2CoreHtml(sketchbook, ctx.mocks.baseUrls),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        const notice = await page.textContent('[data-testid="root-isolation-notice"]');
        assert.ok(notice.includes('--root') && notice.includes('钥匙串'));

        for (const code of [401, 500]) {
          ctx.mocks.mocks.monid.setFault('/v1/wallet/balance', { status: code });
          await page.click('[data-testid="check-bal-fault"]');
          await page.waitForFunction((c) => document.querySelector('[data-testid="bal-fault-msg"]').textContent.includes(String(c)), code);
          const bodyText = await page.evaluate(() => document.body.innerText);
          ctx.assert.noSensitiveLeak(bodyText, [fakeSecret], `Settings ${code}`);
        }
        return '--root isolation notice & 401/500 balance degradation verified';
      });
    },
  },
  {
    id: 'FI-12-T2-06',
    feature: 'FI-12',
    tier: 2,
    title: 'Pending inbox 投递校验失败 banner & rapid double-click Approve idempotency',
    tags: ['pending-review', 'idempotency'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          agentInboxQueue: {
            pendingSnapshots: [],
            rejectedFiles: ['corrupt-neg-drop.json'],
            processedFiles: [],
          },
        });
        return openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          await page.click('[data-testid="scan-agent-inbox-btn"]');
          const rejectedEl = page.locator('[data-testid="inbox-rejected-files"]');
          await rejectedEl.waitFor({ state: 'visible', timeout: 3000 });
          assert.ok((await rejectedEl.textContent()).includes('corrupt-neg-drop.json'));

          const approveBtn = page.locator('[data-testid="approve-pending-pend_01"]');
          await approveBtn.waitFor({ state: 'visible' });
          await page.evaluate(() => {
            const btn = document.querySelector('[data-testid="approve-pending-pend_01"]');
            btn?.click();
            btn?.click();
          });
          await page.waitForFunction(() => !document.querySelector('[data-testid="pending-item-pend_01"]'));
          assert.equal(await page.locator('[data-testid="pending-item-pend_01"]').count(), 0);
          assert.equal(await page.textContent('[data-testid="pending-count-badge"]'), '待确认 1 条');
          return 'Real SPA rejected inbox banner & double-click Approve idempotency verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/accounts',
        html: buildTier2CoreHtml(sketchbook, ctx.mocks.baseUrls),
        colorScheme: 'light',
      }, async (page) => {
        assert.ok((await page.textContent('[data-testid="rejected-banner"]')).includes('投递校验失败'));
        await page.click('[data-testid="approve-once"]');
        await page.click('[data-testid="approve-once"]');
        assert.equal(await page.textContent('[data-testid="approve-count"]'), '1');
        return 'Rejected inbox banner & double-click Approve idempotency verified';
      });
    },
  },
];
