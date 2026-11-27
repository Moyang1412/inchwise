import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  buildAppSeedFromDomainBWorkspace,
  buildAppSeedFromWorkbenchState,
  installAppMockBridge,
  localCivilDateKey,
} from '../../lib/app-mock-bridge.mjs';
import {
  auditSketchbookPage,
  buildSketchbookCss,
  loadDomainBFixtures,
  openDomainBPage,
} from '../../lib/domain-b-visual-ext.mjs';
import { findPersonalPathHitsInText } from '../tier1/domain-c-fi17-oss-release.mjs';
import {
  extractFunctionBody,
  findFunctionBodyOpenBrace,
  findMatchingCloseParen,
  findTopLevelSemicolon,
} from '../tier2/domain-c-fi15-sidecar.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../../../..');

function loadJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

export const cases = [
  {
    id: 'FI-17-T5-01',
    feature: 'FI-17',
    tier: 5,
    title: 'Whitebox adversarial: winPattern blocks Default-bob / Public.alice bypass & CI removes Alice|',
    tags: ['tier5', 'whitebox', 'oss-hygiene', 'regex'],
    async run() {
      const winRoot = ['C:', 'Users'].join('\\');
      const winFwdRoot = ['C:', 'Users'].join('/');
      const blockedInputs = [
        `${winRoot}\\Default-bob\\secret.txt`,
        `${winRoot}\\Public.alice\\secret.txt`,
        `${winRoot}\\Default_test\\secret.txt`,
        `${winRoot}\\Default bob\\secret.txt`,
        `${winFwdRoot}/Public-dev/token.txt`,
        `${winRoot}\\tester_home\\secret.txt`,
      ];
      for (const sample of blockedInputs) {
        const hits = findPersonalPathHitsInText(sample);
        assert.deepEqual(hits, [1], `winPattern MUST intercept bypass input: ${sample}`);
      }

      const allowedInputs = [
        `${winRoot}\\Public\\AppData\\Local`,
        `'${winRoot}\\Public'`,
        `${winRoot}\\Default\\doc.txt`,
        `${winRoot}\\Default User\\AppData\\Roaming`,
        `${winRoot}\\runneradmin\\work`,
        `${winRoot}\\<username>\\AppData`,
      ];
      for (const sample of allowedInputs) {
        const hits = findPersonalPathHitsInText(sample);
        assert.deepEqual(hits, [], `winPattern MUST allow standard placeholder: ${sample}`);
      }

      const ciPath = path.join(REPO_ROOT, '.github', 'workflows', 'ci.yml');
      const ciContent = fs.readFileSync(ciPath, 'utf8');
      assert.equal(ciContent.includes('Alice|'), false, 'ci.yml must not retain redundant Alice| branch');
      return 'winPattern boundary tightened (5 bypasses blocked, 5 placeholders allowed) + ci.yml cleaned';
    },
  },
  {
    id: 'FI-15-T5-02',
    feature: 'FI-15',
    tier: 5,
    title: 'Whitebox adversarial: sidecar lexer skips regex literals /[;{)]/ while preserving division /',
    tags: ['tier5', 'whitebox', 'sidecar', 'lexer'],
    async run() {
      const sampleFn = 'function foo(re = /[;{)]/, deps = {}) { return deps; }';
      const openParen = sampleFn.indexOf('(');
      assert.equal(findMatchingCloseParen(sampleFn, openParen), 36);
      assert.equal(findFunctionBodyOpenBrace(sampleFn, 0), 38);
      assert.equal(extractFunctionBody(sampleFn, 'function foo('), sampleFn);

      const sampleSemi = 'const re = /[;{)]/; const x = 1;';
      assert.equal(findTopLevelSemicolon(sampleSemi, 0), 18);

      const sampleDivAndRegex = 'function divTest(x = a / b / 2, re = /\\/[;)]\\//gi) { return x; }';
      const divOpenParen = sampleDivAndRegex.indexOf('(');
      const divCloseParen = findMatchingCloseParen(sampleDivAndRegex, divOpenParen);
      assert.equal(sampleDivAndRegex[divCloseParen], ')');
      assert.ok(divCloseParen > sampleDivAndRegex.indexOf('/gi'));
      assert.equal(extractFunctionBody(sampleDivAndRegex, 'function divTest('), sampleDivAndRegex);

      return 'sidecar lexer regex-literal & division disambiguation verified';
    },
  },
  {
    id: 'FI-12-T5-03',
    feature: 'FI-12',
    tier: 5,
    title: 'Whitebox adversarial: app-mock-bridge rename_brand & approve_pending_snapshot match Rust contracts',
    tags: ['tier5', 'whitebox', 'mock-rust-parity'],
    async run(ctx) {
      const today = localCivilDateKey(0);
      const yday = localCivilDateKey(-1);
      const seed = {
        accounts: [
          { id: 'acc_a', brand: 'BrandA', platform: 'B站', displayName: 'A号', url: 'https://space.bilibili.com/1', enabled: true, notes: '', avatarUrl: null },
          { id: 'acc_b', brand: 'BrandB', platform: '抖音', displayName: 'B号', url: 'https://example.com/2', enabled: true, notes: '', avatarUrl: null },
        ],
        platformBindings: {},
        accountSnapshots: [
          {
            id: 'snap_active_1',
            accountId: 'acc_a',
            date: yday,
            followers: 1000,
            views: 5000,
            likes: 300,
            works: 10,
            source: 'api:Monid',
            capturedAt: `${yday}T08:00:00Z`,
            status: 'active',
            submittedBy: 'api:Monid',
            submittedAt: `${yday}T08:00:00Z`,
            decidedAt: `${yday}T08:00:00Z`,
            previousValuesNote: '',
          },
          {
            id: 'snap_pend_sidecar',
            accountId: 'acc_a',
            date: yday,
            followers: 1200,
            views: null,
            likes: null,
            works: null,
            source: 'browser:chrome',
            capturedAt: `${yday}T10:00:00Z`,
            status: 'pending',
            submittedBy: 'browser:chrome',
            submittedAt: `${yday}T10:00:00Z`,
            decidedAt: '',
            previousValuesNote: '',
          },
          {
            id: 'snap_active_2',
            accountId: 'acc_b',
            date: today,
            followers: 2000,
            views: 8000,
            likes: 400,
            works: 20,
            source: 'api:TikHub',
            capturedAt: `${today}T08:00:00Z`,
            status: 'active',
            submittedBy: 'api:TikHub',
            submittedAt: `${today}T08:00:00Z`,
            decidedAt: `${today}T08:00:00Z`,
            previousValuesNote: '',
          },
          {
            id: 'snap_pend_manual',
            accountId: 'acc_b',
            date: today,
            followers: 2500,
            views: null,
            likes: null,
            works: null,
            source: 'manual',
            capturedAt: `${today}T10:00:00Z`,
            status: 'pending',
            submittedBy: 'manual',
            submittedAt: `${today}T10:00:00Z`,
            decidedAt: '',
            previousValuesNote: '',
          },
        ],
        followerWorks: {},
        workReviews: {},
      };

      const res = await ctx.appDriver.withPage(
        { url: null, html: null, colorScheme: 'light' },
        async (page) => {
          await installAppMockBridge(page, { seed, baseUrls: ctx.mocks?.baseUrls || {} });
          await page.goto('data:text/html,<!doctype html><html><body>mock parity</body></html>', { waitUntil: 'domcontentloaded' });
          return await page.evaluate(async () => {
            const bridge = window.__INCHWISE_MOCK_BRIDGE__;
            const renamed = await bridge.invoke('rename_brand', { from: 'BrandA', to: 'BrandA2' });
            const approvedNonManual = await bridge.invoke('approve_pending_snapshot', { id: 'snap_pend_sidecar', force: false });
            const approvedManual = await bridge.invoke('approve_pending_snapshot', { id: 'snap_pend_manual', force: false });
            const jsUrlRejected = await bridge.invoke('create_account', {
              input: { brand: 'X', platform: 'B站', displayName: 'Bad', url: 'javascript:alert(1)' },
            }).then(() => false, (err) => String(err.message || err));
            return { renamed, approvedNonManual, approvedManual, jsUrlRejected };
          });
        },
      );

      assert.equal(res.renamed.length, 2, 'rename_brand must return ALL accounts, matching Rust mutations.rs:1226');
      assert.equal(res.renamed.find((a) => a.id === 'acc_a')?.brand, 'BrandA2');
      assert.equal(res.renamed.find((a) => a.id === 'acc_b')?.brand, 'BrandB');

      assert.equal(res.approvedNonManual.status, 'active');
      assert.match(res.approvedNonManual.previousValuesNote, /覆盖前\(.*\): 粉丝=1000.*来源=api:Monid/);
      assert.equal(res.approvedNonManual.views, 5000);
      assert.equal(res.approvedNonManual.likes, 300);
      assert.equal(res.approvedNonManual.works, 10);

      assert.equal(res.approvedManual.status, 'active');
      assert.match(res.approvedManual.previousValuesNote, /覆盖前\(.*\): 粉丝=2000.*来源=api:TikHub/);
      assert.equal(res.approvedManual.views, null, 'manual overwrite must not inherit previous views');
      assert.match(String(res.jsUrlRejected), /http:\/\/|https:\/\//);

      return 'app-mock-bridge rename_brand + approve_pending_snapshot + URL guard aligned with Rust';
    },
  },
  {
    id: 'FI-01-T5-04',
    feature: 'FI-01',
    tier: 5,
    title: 'Whitebox adversarial: inchwise-desktop --root CLI imports leading-blank TSV & rejects javascript:/file: URLs',
    tags: ['tier5', 'whitebox', 'cli', 'tsv', 'url-security'],
    async run(ctx) {
      if (ctx.mode !== 'app') {
        const mutationsSrc = fs.readFileSync(path.join(REPO_ROOT, 'desktop', 'src-tauri', 'src', 'state', 'mutations.rs'), 'utf8');
        const cliSrc = fs.readFileSync(path.join(REPO_ROOT, 'desktop', 'src-tauri', 'src', 'sidecar', 'cli.rs'), 'utf8');
        assert.ok(mutationsSrc.includes('.lines()') && mutationsSrc.includes('!l.trim().is_empty()'), 'mutations.rs must skip leading blank lines in DelimitedTable::parse');
        assert.ok(mutationsSrc.includes('validate_optional_http_url'), 'mutations.rs must enforce HTTP(S) URL whitelist');
        assert.ok(cliSrc.includes('run_account_create') && cliSrc.includes('run_account_import'), 'cli.rs must expose account create/import');
        return 'selfcheck: Rust DelimitedTable::parse + URL whitelist + CLI subcommands verified in source';
      }

      assert.ok(ctx.appDriver.appBin, '--mode app requires --app-bin for Tier 5 CLI verification');
      const rootDir = ctx.sandbox.makeRootDir('t5-cli-adv');

      // 1. Valid account create
      const okCreate = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
        '--root', rootDir,
        'account', 'create',
        '--brand', '对抗品牌',
        '--platform', 'B站',
        '--name', '合法账号',
        '--url', 'https://space.bilibili.com/12345',
      ], { cwd: rootDir, timeoutMs: 15000 });
      assert.equal(okCreate.status, 0, okCreate.stderr || okCreate.stdout);
      const createdJson = JSON.parse(okCreate.stdout);
      assert.equal(createdJson.ok, true);
      const accountId = createdJson.account?.id;
      assert.ok(accountId, 'created account must return id');

      // 2. Reject javascript: and file: URLs in Rust CLI
      for (const badUrl of ['javascript:alert(1)', 'file:///etc/passwd', 'data:text/html,xss']) {
        const badRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
          '--root', rootDir,
          'account', 'create',
          '--brand', '对抗品牌',
          '--platform', '抖音',
          '--name', '非法协议号',
          '--url', badUrl,
        ], { cwd: rootDir, timeoutMs: 15000 });
        assert.notEqual(badRes.status, 0, `CLI must reject malicious URL: ${badUrl}`);
        const badJson = JSON.parse(badRes.stdout);
        assert.equal(badJson.ok, false);
        assert.match(badJson.error, /http:\/\/|https:\/\//);
      }

      // 3. Leading blank lines + BOM + CRLF + TSV import via CLI
      const tsvPath = path.join(rootDir, 'leading-blank.tsv');
      fs.writeFileSync(
        tsvPath,
        '\uFEFF\r\n  \r\n日期\t粉丝\t播放\r\n2026-11-25\t1.2万\t5万\r\n2026-11-26\t1.5万\t6万\r\n',
        'utf8',
      );
      const impRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
        '--root', rootDir,
        'account', 'import',
        '--account', accountId,
        '--file', tsvPath,
      ], { cwd: rootDir, timeoutMs: 15000 });
      assert.equal(impRes.status, 0, impRes.stderr || impRes.stdout);
      const impJson = JSON.parse(impRes.stdout);
      assert.equal(impJson.ok, true);
      assert.deepEqual(impJson.headers, ['日期', '粉丝', '播放']);
      assert.equal(impJson.importedCount, 2);

      const exportedRes = await ctx.sandbox.runCmd(ctx.appDriver.appBin, [
        '--root', rootDir,
        'account', 'export',
      ], { cwd: rootDir, timeoutMs: 15000 });
      assert.equal(exportedRes.status, 0, exportedRes.stderr || exportedRes.stdout);
      const exportedJson = JSON.parse(exportedRes.stdout);
      const followersList = exportedJson.snapshots
        .filter((s) => s.accountId === accountId && s.status === 'active')
        .map((s) => s.followers)
        .sort((a, b) => a - b);
      assert.deepEqual(followersList, [12000, 15000]);

      return `CLI verified leading-blank TSV (3 cols, 2 rows imported) & rejected javascript:/file:/data: URLs`;
    },
  },
  {
    id: 'FI-11-T5-05',
    feature: 'FI-11',
    tier: 5,
    title: 'Whitebox adversarial: 6-route requireTabular + .wb-metric-grid filter & UI concurrency/URL guards',
    tags: ['tier5', 'whitebox', 'visual', 'concurrency', 'url-security'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);

      if (ctx.mode !== 'app') {
        const html = `<!doctype html><html lang="zh-CN" data-sketch-theme="light"><head><meta charset="utf-8"/>
        <style>${buildSketchbookCss()}
          .wb-metric-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; font-variant-numeric: normal; }
          .tabular-nums { font-variant-numeric: tabular-nums; }
        </style></head><body>
        <div id="root" class="app-shell" data-sketch-root>
          <aside class="sidebar"><div style="font-weight:700;">积微 Inchwise</div>
            <button type="button" class="chip active">复盘</button>
          </aside>
          <main class="main-stage"><div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
            <div class="content-layer">
              <section class="sketch-card" data-card><h1 style="margin:0;">容器过滤测试</h1>
                <div class="wb-metric-grid" data-testid="review-metric-grid">
                  <div><span class="wb-metric-value tabular-nums">12,340</span></div>
                  <div><span class="wb-metric-value tabular-nums">456</span></div>
                </div>
                <button type="button" class="btn-primary" data-primary="true">保存复盘</button>
              </section>
            </div>
          </main>
        </div></body></html>`;

        await openDomainBPage(ctx, { html, colorScheme: 'light' }, async (page) => {
          await auditSketchbookPage(page, {
            theme: 'light',
            checkBackdrop: true,
            checkOverlap: true,
            requireTabular: true,
          });
        });
        return 'selfcheck: .wb-metric-grid container filtered while leaf tabular-nums checked';
      }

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

      // 1. All 6 routes x 2 themes with requireTabular: true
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
      }

      // 2. AccountConnectModal rejects javascript:alert(1) in real built UI
      await openDomainBPage(ctx, {
        route: '/#/accounts',
        colorScheme: 'light',
        seed: fullSeed,
        localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
      }, async (page) => {
        await page.evaluate(() => {
          window.__T5_CREATE_CALLS__ = 0;
          const orig = window.__INCHWISE_MOCK_BRIDGE__.invoke.bind(window.__INCHWISE_MOCK_BRIDGE__);
          window.__INCHWISE_MOCK_BRIDGE__.invoke = async (cmd, args) => {
            if (cmd === 'create_account') window.__T5_CREATE_CALLS__ += 1;
            return orig(cmd, args);
          };
        });
        await page.click('[data-testid="accounts-header-create-btn"]');
        await page.waitForSelector('[data-testid="account-connect-modal"][open]');
        await page.fill('[data-testid="connect-url-input"]', 'javascript:alert(1)');
        await page.click('[data-testid="connect-confirm-btn"]');
        await page.waitForSelector('[data-testid="account-connect-modal"] [role="alert"]');
        const alertText = await page.textContent('[data-testid="account-connect-modal"] [role="alert"]');
        assert.match(alertText || '', /http:\/\/|https:\/\//);
        const calls = await page.evaluate(() => window.__T5_CREATE_CALLS__);
        assert.equal(calls, 0, 'AccountConnectModal must not call create_account for javascript: URL');
      });

      // 3. ScheduleModal same-frame double submit invokes create_publish_schedule only once
      await openDomainBPage(ctx, {
        route: '/#/schedule',
        colorScheme: 'light',
        seed: fullSeed,
        localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
      }, async (page) => {
        await page.click('[data-testid="schedule-new-btn"]');
        await page.waitForSelector('[data-testid="schedule-modal-dialog"][open]');
        await page.fill('[data-testid="schedule-title-input"]', '同帧并发测试选题');

        await page.evaluate(() => {
          window.__T5_SCHED_CALLS__ = 0;
          const orig = window.__INCHWISE_MOCK_BRIDGE__.invoke.bind(window.__INCHWISE_MOCK_BRIDGE__);
          window.__INCHWISE_MOCK_BRIDGE__.invoke = async (cmd, args) => {
            if (cmd === 'create_publish_schedule') {
              window.__T5_SCHED_CALLS__ += 1;
              return await new Promise((resolve) => {
                window.__T5_RESOLVE_SCHED__ = async () => resolve(await orig(cmd, args));
              });
            }
            return orig(cmd, args);
          };
          const form = document.querySelector('[data-testid="schedule-modal-dialog"] form');
          form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
          form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
        });

        const calls = await page.evaluate(() => window.__T5_SCHED_CALLS__);
        assert.equal(calls, 1, 'ScheduleModal same-frame double submit must invoke IPC only once');
        await page.evaluate(() => window.__T5_RESOLVE_SCHED__());
        await page.waitForSelector('[data-testid="schedule-modal-dialog"]', { state: 'hidden' });
      });

      // 4. BenchmarkAccountModal stale resolve_gateway_account dropped after input change
      await openDomainBPage(ctx, {
        route: '/#/benchmark',
        colorScheme: 'light',
        seed: fullSeed,
        localStorage: { 'inchwise.ui.onboardingCompleted': 'true' },
      }, async (page) => {
        await page.click('[data-testid="benchmark-tab-bloggers"]');
        await page.click('[data-testid="benchmark-add-blogger-btn"]');
        await page.waitForSelector('[data-testid="benchmark-account-modal"][open]');
        await page.selectOption('[data-testid="benchmark-account-platform-select"]', 'B站');
        await page.fill('[data-testid="benchmark-account-input"]', 'slow-query');

        await page.evaluate(() => {
          const orig = window.__INCHWISE_MOCK_BRIDGE__.invoke.bind(window.__INCHWISE_MOCK_BRIDGE__);
          window.__INCHWISE_MOCK_BRIDGE__.invoke = async (cmd, args) => {
            if (cmd === 'resolve_gateway_account') {
              return await new Promise((resolve) => {
                window.__T5_RESOLVE_STALE__ = () => resolve([
                  { id: 'stale_uid', name: 'StaleBlogger', handle: '@stale', avatarUrl: null, followers: 100, profileUrl: null },
                ]);
              });
            }
            return orig(cmd, args);
          };
        });

        await page.click('[data-testid="benchmark-account-resolve-btn"]');
        await page.fill('[data-testid="benchmark-account-input"]', 'https://space.bilibili.com/99999');
        await page.evaluate(async () => {
          window.__T5_RESOLVE_STALE__();
          await Promise.resolve();
          await Promise.resolve();
        });

        const staleCardCount = await page.locator('[data-testid="benchmark-candidate-stale_uid"]').count();
        assert.equal(staleCardCount, 0, 'Stale resolve_gateway_account response must not populate candidates');
        const nameVal = await page.inputValue('[data-testid="benchmark-account-name-input"]');
        assert.equal(nameVal, '', 'Stale resolve_gateway_account response must not populate displayName');
      });

      return 'app: all 6 routes x 2 themes requireTabular PASS + UI concurrency & URL guards PASS';
    },
  },
];
