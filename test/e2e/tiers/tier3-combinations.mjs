import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import {
  DIST_BIN_PATH,
  FIXTURES_DIR,
  PROJECT_ROOT,
  assertCmdExit,
  captureStateFingerprint,
  localDayOffset,
  runCheck,
  runCmd,
} from '../lib/harness.mjs';
import {
  createSidecarSandbox,
  runSidecarHub,
  runSidecarNodeEval,
} from '../lib/sidecar-sandbox.mjs';

export async function runTier3(ctx) {
  const results = [];

  // T3-01 (static + full): Stubbed Sidecar <-> Stub Inchwise <-> Widget HTTP inside isolated runSidecarNodeEval
  results.push(await runCheck(ctx, {
    id: 'T3-01-stub-sidecar-widget-pipeline',
    tier: 3,
    feature: 'F2,F4,F6,F9',
    title: 'End-to-end Sidecar <-> Stub Inchwise <-> Widget HTTP (/api/widget, /widget, /api/widget/img) in isolated sandbox',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx);
    const previewRes = assertCmdExit(await runSidecarHub(sandbox, ['widget-preview']), 0, 'hub.mjs widget-preview');
    const preview = JSON.parse(previewRes.stdout);
    assert.equal(preview.activeOnly, true);
    assert.equal(preview.totalFollowers, 19567);
    assert.ok(preview.brands.some((b) => b.platforms.some((p) => p.platform === 'TikTok')));
    assert.ok(preview.brands.some((b) => b.platforms.some((p) => p.platform === '视频号')));

    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const wsUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'widget-server.mjs')).href;

    const evalRes = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import assert from 'node:assert/strict';
      import { loadConfig } from ${JSON.stringify(cfgUrl)};
      import { startWidgetServer } from ${JSON.stringify(wsUrl)};

      assert.equal(process.env.HOME, ${JSON.stringify(sandbox.homeDir)});
      const cfg = loadConfig(${JSON.stringify(sandbox.configPath)}, { supportRoot: ${JSON.stringify(sandbox.supportDir)} });
      const srv = await startWidgetServer({
        config: { ...cfg, web: { ...cfg.web, host: '127.0.0.1', port: 0, widgetToken: ${JSON.stringify(sandbox.widgetToken)} } },
        rootOverride: ${JSON.stringify(sandbox.workspaceDir)},
        thumbCacheDir: ${JSON.stringify(sandbox.thumbCacheDir)},
      });
      try {
        const apiRes = await fetch(srv.url + '/api/widget?t=' + encodeURIComponent(${JSON.stringify(sandbox.widgetToken)}));
        assert.equal(apiRes.status, 200);
        assert.equal(apiRes.headers.get('x-inchwise-readonly'), '1');
        const data = await apiRes.json();
        assert.equal(data.activeOnly, true);
        assert.equal(data.totalFollowers, 19567);
        assert.equal(data.latestEpisode.hasCover, true);
        assert.equal(data.latestEpisode.coverPath, undefined);

        const pageRes = await fetch(srv.url + '/widget?t=' + encodeURIComponent(${JSON.stringify(sandbox.widgetToken)}));
        assert.equal(pageRes.status, 200);
        const html = await pageRes.text();
        assert.match(html, /积微双品牌只读小组件/);
        const embedded = JSON.parse(html.match(/const code = (".*?");\\n/s)[1]);
        assert.match(embedded, /Script\\.complete\\(\\)/);
        assert.equal(embedded.includes('__WIDGET_TOKEN__'), false);

        const imgRes = await fetch(srv.url + '/api/widget/img?t=' + encodeURIComponent(${JSON.stringify(sandbox.widgetToken)}) + '&w=240');
        assert.equal(imgRes.status, 200);
        const imgBuf = Buffer.from(await imgRes.arrayBuffer());
        assert.ok(imgBuf.length > 50, 'Expected non-empty widget thumbnail');
        console.log(JSON.stringify({ imgBytes: imgBuf.length }));
      } finally {
        srv.server.closeAllConnections?.();
        await new Promise((resolve) => srv.server.close(resolve));
      }
    `), 0, 'stub widget-server eval');

    const { imgBytes } = JSON.parse(evalRes.stdout.trim());
    const calls = sandbox.readInvocations();
    assert.ok(calls.length >= 3, 'Expected stub INCHWISE_BIN invocations for preview, /api/widget, /api/widget/img');
    assert.ok(calls.every((c) => c.args.includes(sandbox.workspaceDir)), 'Every bridge call must pass isolated --root');
    return `stub pipeline passed (calls=${calls.length}, imgBytes=${imgBytes})`;
  }));

  // T3-01 (full): Live cross-process Inchwise CLI -> Sidecar hub/widget-server HTTP -> SHA-256 invariance
  results.push(await runCheck(ctx, {
    id: 'T3-01-live-sidecar-native-cross-process',
    tier: 3,
    feature: 'F2,F4,F9,F14',
    title: 'Live cross-process Inchwise CLI -> isolated Sidecar hub/widget-server HTTP -> read-only state.json SHA-256 invariance',
    requiresFull: true,
  }, async () => {
    const ws = ctx.makeWorkspaceDir('live-cross');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', ws], { env: ctx.childEnv }), 0, 'seed-extended');

    const today = localDayOffset(0);
    const yesterday = localDayOffset(-1);

    const addSnap = async (args) => assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['account', 'snapshot', 'add', ...args, '--root', ws], { env: ctx.childEnv }),
      0,
      `snapshot add ${args.join(' ')}`
    );

    await addSnap(['--account', 'acct_modian_bilibili', '--date', yesterday, '--followers', '12000', '--source', 'browser:modian']);
    await addSnap(['--account', 'acct_modian_bilibili', '--date', today, '--followers', '12345', '--source', 'browser:modian']);
    await addSnap(['--account', 'acct_moyang_bilibili', '--date', today, '--followers', '4567', '--source', 'browser:moyang']);
    await addSnap(['--account', 'acct_modian_youtube', '--date', today, '--followers', '999999', '--source', 'agent:e2e-probe']);

    const statePath = path.join(ws, 'state.json');
    const fpBefore = captureStateFingerprint(statePath);
    assert.equal(fpBefore.exists, true);

    for (const exportTarget of ['accounts', 'widget-summary', 'account-works']) {
      assertCmdExit(await runCmd(DIST_BIN_PATH, ['--export', exportTarget, '--root', ws], { env: ctx.childEnv }), 0, `--export ${exportTarget}`);
    }
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['account', 'list', '--json', '--root', ws], { env: ctx.childEnv }), 0, 'account list');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['account', 'export', '--json', '--root', ws], { env: ctx.childEnv }), 0, 'account export');

    const sandbox = createSidecarSandbox(ctx);
    const liveEnv = {
      ...sandbox.env,
      INCHWISE_BIN: DIST_BIN_PATH,
      INCHWISE_ROOT: ws,
    };
    const cfg = JSON.parse(fs.readFileSync(sandbox.configPath, 'utf8'));
    cfg.inchwiseBin = DIST_BIN_PATH;
    cfg.inchwiseRoot = ws;
    fs.writeFileSync(sandbox.configPath, JSON.stringify(cfg, null, 2), 'utf8');

    const previewRes = assertCmdExit(
      await runSidecarHub(sandbox, ['widget-preview'], { env: liveEnv }),
      0,
      'live hub.mjs widget-preview'
    );
    const previewJson = JSON.parse(previewRes.stdout);
    assert.equal(previewJson.activeOnly, true);
    assert.equal(previewJson.totalFollowers, 16912, 'Pending 999999 snapshot must be excluded from active widget summary');

    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const wsUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'widget-server.mjs')).href;
    const evalRes = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import assert from 'node:assert/strict';
      import { loadConfig } from ${JSON.stringify(cfgUrl)};
      import { startWidgetServer } from ${JSON.stringify(wsUrl)};

      assert.equal(process.env.HOME, ${JSON.stringify(sandbox.homeDir)});
      const loadedCfg = loadConfig(${JSON.stringify(sandbox.configPath)}, { supportRoot: ${JSON.stringify(sandbox.supportDir)} });
      assert.equal(loadedCfg.inchwiseBin, ${JSON.stringify(DIST_BIN_PATH)});
      assert.equal(loadedCfg.inchwiseRoot, ${JSON.stringify(ws)});

      const srv = await startWidgetServer({
        config: { ...loadedCfg, web: { ...loadedCfg.web, host: '127.0.0.1', port: 0, widgetToken: ${JSON.stringify(sandbox.widgetToken)} } },
        rootOverride: ${JSON.stringify(ws)},
        thumbCacheDir: ${JSON.stringify(sandbox.thumbCacheDir)},
      });
      try {
        const httpRes = await fetch(srv.url + '/api/widget?t=' + encodeURIComponent(${JSON.stringify(sandbox.widgetToken)}));
        assert.equal(httpRes.status, 200);
        const data = await httpRes.json();
        assert.equal(data.activeOnly, true);
        assert.equal(data.totalFollowers, 16912);
        console.log(JSON.stringify({ totalFollowers: data.totalFollowers }));
      } finally {
        srv.server.closeAllConnections?.();
        await new Promise((resolve) => srv.server.close(resolve));
      }
    `, { env: liveEnv }), 0, 'T3 live widget-server');
    assert.equal(JSON.parse(evalRes.stdout.trim()).totalFollowers, 16912);

    const fpAfter = captureStateFingerprint(statePath);
    assert.equal(fpAfter.sha256, fpBefore.sha256, 'Read-only exports and widget queries modified state.json!');
    return `live pipeline totalFollowers=${previewJson.totalFollowers}, stateHash=${fpAfter.sha256.slice(0, 12)}`;
  }));

  // T3-02 (static + full): Multi-brand login scope
  results.push(await runCheck(ctx, {
    id: 'T3-02-sidecar-multi-brand-login-scope',
    tier: 3,
    feature: 'F3,F4,F9',
    title: 'Sidecar hub.login scopes browser tabs strictly to brand-enabled platforms in stubbed sandbox',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx, {
      extraConfig: {
        profiles: {
          墨点实验室: { key: 'modian', chromePort: 9333 },
          品牌组合测试: { key: 'brand-alpha', chromePort: 9335 },
        },
      },
    });
    const checkTikTok = ctx.mode === 'full';
    const hubUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'hub.mjs')).href;
    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const dbUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'db.mjs')).href;
    const res = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import assert from 'node:assert/strict';
      import { createHub } from ${JSON.stringify(hubUrl)};
      import { loadConfig, LOGIN_PAGES } from ${JSON.stringify(cfgUrl)};
      import { openSidecarDB } from ${JSON.stringify(dbUrl)};

      const cfg = loadConfig();
      const db = openSidecarDB();
      const opened = [];
      const hub = createHub({
        config: cfg,
        db,
        createDriver: () => ({
          async openForLogin(urls) { opened.push(...urls); },
          async close() {},
        }),
      });
      try {
        const modian = await hub.login({ brand: '墨点实验室' });
        assert.deepEqual(modian.platforms, ['bilibili', 'channels']);
        assert.deepEqual(opened, [LOGIN_PAGES.bilibili, LOGIN_PAGES.channels]);

        if (${JSON.stringify(checkTikTok)}) {
          opened.length = 0;
          const alpha = await hub.login({ brand: '品牌组合测试' });
          assert.ok(alpha.platforms.includes('tiktok'), 'Expected tiktok in alpha platforms: ' + alpha.platforms);
          assert.ok(alpha.platforms.includes('channels'), 'Expected channels in alpha platforms: ' + alpha.platforms);
          assert.ok(opened.includes(LOGIN_PAGES.tiktok));
        }
        console.log(JSON.stringify({ modianPlatforms: modian.platforms, fullChecked: ${JSON.stringify(checkTikTok)} }));
      } finally {
        db.close();
      }
    `), 0, 'hub.login brand scoping');
    return res.stdout.trim();
  }));

  // T3-02 (full): TikTok & WeChat Channels native export & --verify-ui
  results.push(await runCheck(ctx, {
    id: 'T3-02-tiktok-channels-native-export-and-ui',
    tier: 3,
    feature: 'F1,F3,F6,F7',
    title: 'Seeded TikTok + WeChat Channels accounts export cleanly via --export accounts/widget-summary and pass --verify-ui',
    requiresFull: true,
  }, async () => {
    const ws = ctx.makeWorkspaceDir('t3-02-tiktok');
    fs.copyFileSync(path.join(FIXTURES_DIR, 'tiktok-channels-seed-state.json'), path.join(ws, 'state.json'));

    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', ws], { env: ctx.childEnv }), 0, 'T3-02 migrate & seed');
    const today = localDayOffset(0);
    assertCmdExit(await runCmd(DIST_BIN_PATH, [
      'account', 'snapshot', 'add',
      '--account', 'acct_brand_alpha_tiktok',
      '--date', today,
      '--followers', '4567',
      '--source', 'browser:brand-alpha',
      '--root', ws,
    ], { env: ctx.childEnv }), 0, 'T3-02 tiktok snapshot');
    assertCmdExit(await runCmd(DIST_BIN_PATH, [
      'account', 'snapshot', 'add',
      '--account', 'acct_brand_alpha_channels',
      '--date', today,
      '--followers', '3000',
      '--source', 'browser:brand-alpha',
      '--root', ws,
    ], { env: ctx.childEnv }), 0, 'T3-02 channels snapshot');

    const accExport = JSON.parse(assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--export', 'accounts', '--root', ws], { env: ctx.childEnv }),
      0,
      'T3-02 --export accounts'
    ).stdout);
    assert.equal(accExport.ok, true);
    const alphaAccounts = (accExport.accounts || []).filter((a) => a.brand === '品牌组合测试');
    assert.ok(alphaAccounts.some((a) => a.platform === 'TikTok'), 'Expected TikTok account in --export accounts');
    assert.ok(alphaAccounts.some((a) => a.platform === '视频号'), 'Expected 视频号 account in --export accounts');

    const widgetExport = JSON.parse(assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--export', 'widget-summary', '--root', ws], { env: ctx.childEnv }),
      0,
      'T3-02 --export widget-summary'
    ).stdout);
    assert.equal(widgetExport.activeOnly, true);
    const alphaBrand = (widgetExport.brands || []).find((b) => b.brand === '品牌组合测试');
    assert.ok(alphaBrand, 'Expected 品牌组合测试 in widget-summary');
    assert.equal(alphaBrand.totalFollowers, 7567);
    assert.ok(alphaBrand.platforms.some((p) => p.platform === 'TikTok'));
    assert.ok(alphaBrand.platforms.some((p) => p.platform === '视频号'));

    const uiRes = assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--verify-ui', '--root', ws], { env: ctx.childEnv, timeoutMs: 180000 }),
      0,
      'T3-02 --verify-ui'
    );
    const ui = JSON.parse(uiRes.stdout);
    assert.equal(ui.ok, true, `T3-02 verify-ui issues: ${JSON.stringify(ui.issues)}`);
    assert.equal(ui.issueCount, 0);
    assert.ok(Array.isArray(ui.workspaceVisualMetrics) && ui.workspaceVisualMetrics.length >= 15);
    return `TikTok+Channels export & verify-ui passed (totalFollowers=${alphaBrand.totalFollowers})`;
  }));

  // T3-03 (full): Seeded benchmark & schedule views verified in --self-test + --verify-ui
  results.push(await runCheck(ctx, {
    id: 'T3-03-benchmark-schedule-and-selftest',
    tier: 3,
    feature: 'F8,F10,F13',
    title: 'Seeded benchmark & schedule views pass Inchwise --self-test and --verify-ui VisualLanguage invariants',
    requiresFull: true,
  }, async () => {
    const st = assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--self-test'], { env: ctx.childEnv, timeoutMs: 180000 }),
      0,
      'T3-03 --self-test'
    );
    assert.match(st.stdout, /Self-test passed:/);

    const ws = ctx.makeWorkspaceDir('t3-03-bench-sched');
    const shots = ctx.makeTempDir('t3-03-shots');
    assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--dump-snapshots', shots, '--root', ws], {
        env: { ...ctx.childEnv, INCHWISE_SNAPSHOT_SEED_WORKS: '1' },
        timeoutMs: 240000,
      }),
      0,
      'T3-03 seed via --dump-snapshots'
    );

    const uiRes = assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--verify-ui', '--root', ws], { env: ctx.childEnv, timeoutMs: 180000 }),
      0,
      'T3-03 --verify-ui'
    );
    const ui = JSON.parse(uiRes.stdout);
    assert.equal(ui.ok, true, `T3-03 verify-ui issues: ${JSON.stringify(ui.issues)}`);
    assert.equal(ui.issueCount, 0);
    assert.ok(Array.isArray(ui.workspaceVisualMetrics) && ui.workspaceVisualMetrics.length >= 15);

    const byMode = Object.fromEntries(ui.workspaceVisualMetrics.map((m) => [m.mode, m]));
    for (const mode of ['light:schedule', 'dark:schedule', 'compact-light:schedule', 'light:benchmarks', 'dark:benchmarks', 'compact-light:benchmarks']) {
      const m = byMode[mode];
      assert.ok(m, `Missing visual metrics for ${mode}`);
      assert.equal(m.borderedContainerNesting, 0, `${mode}: borderedContainerNesting=${m.borderedContainerNesting}`);
      assert.ok(m.filledBadgeGroups <= 1, `${mode}: filledBadgeGroups=${m.filledBadgeGroups}`);
      assert.ok(m.boldLabels <= 3, `${mode}: boldLabels=${m.boldLabels}`);
      assert.ok(m.primaryButtons <= 1, `${mode}: primaryButtons=${m.primaryButtons}`);
    }
    return `T3-03 self-test + 6 schedule/benchmarks UI modes verified`;
  }));

  // T3-04 (static + full): Isolated comments collection path + --verify-ui insights metrics
  results.push(await runCheck(ctx, {
    id: 'T3-04-comments-review-insights-pipeline',
    tier: 3,
    feature: 'F9,F11,F12',
    title: ctx.mode === 'full'
      ? 'Isolated Sidecar collectComments bridge (--export accounts/account-works) + --verify-ui insights metrics'
      : 'Isolated Sidecar collectComments bridge (--export accounts/account-works) writes 0600 inchwise-comments.v1 files',
  }, async () => {
    let targetRoot;
    let sandbox;
    let evalEnv;

    if (ctx.mode === 'full') {
      targetRoot = ctx.makeWorkspaceDir('t3-04-comments');
      const shots = ctx.makeTempDir('t3-04-shots');
      assertCmdExit(
        await runCmd(DIST_BIN_PATH, ['--dump-snapshots', shots, '--root', targetRoot], {
          env: { ...ctx.childEnv, INCHWISE_SNAPSHOT_SEED_WORKS: '1' },
          timeoutMs: 240000,
        }),
        0,
        'T3-04 seed works'
      );
      sandbox = createSidecarSandbox(ctx);
      evalEnv = {
        ...sandbox.env,
        INCHWISE_BIN: DIST_BIN_PATH,
        INCHWISE_ROOT: targetRoot,
      };
      const cfg = JSON.parse(fs.readFileSync(sandbox.configPath, 'utf8'));
      cfg.inchwiseBin = DIST_BIN_PATH;
      cfg.inchwiseRoot = targetRoot;
      fs.writeFileSync(sandbox.configPath, JSON.stringify(cfg, null, 2), 'utf8');
    } else {
      sandbox = createSidecarSandbox(ctx, {
        stubWorks: {
          ok: true,
          accounts: [
            {
              accountId: 'acct_modian_bilibili',
              works: [
                { id: 'BV1e2eStub01', title: 'E2E 评论采集测试', comments: 12 },
              ],
            },
          ],
        },
      });
      targetRoot = sandbox.workspaceDir;
      evalEnv = sandbox.env;
    }

    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const dbUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'db.mjs')).href;
    const commentsUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'comments.mjs')).href;

    const evalRes = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import assert from 'node:assert/strict';
      import fs from 'node:fs';
      import path from 'node:path';
      import { loadConfig } from ${JSON.stringify(cfgUrl)};
      import { openSidecarDB } from ${JSON.stringify(dbUrl)};
      import { collectComments } from ${JSON.stringify(commentsUrl)};

      const cfg = loadConfig();
      const db = openSidecarDB();
      const mockDrv = {
        async ensure() {},
        async shutdownIfStarted() {},
        async close() {},
      };
      const mockReader = async (_drv, works, _limits, onRead) => {
        const out = {};
        for (const w of works) {
          out[w.id] = {
            total: 8,
            truncated: false,
            closed: false,
            comments: [
              { id: 'c0', author: '观众1', text: 'O&#39;Eat &amp; 路线怎么选？有地图吗？', likes: 42, timeText: '刚刚' },
              { id: 'c1', author: '观众2', text: '讲得清楚，路线很实用', likes: 18, timeText: '1小时前' },
              { id: 'c2', author: '观众3', text: '求一份骑行路线图', likes: 11, timeText: '2小时前' },
              { id: 'c3', author: '观众4', text: '第二段太绕了', likes: 6, timeText: '3小时前' },
              { id: 'c4', author: '观众5', text: '喜欢这种城市骑行', likes: 5, timeText: '4小时前' },
              { id: 'c5', author: '观众6', text: '晚上骑安全吗？', likes: 9, timeText: '5小时前' },
              { id: 'c6', author: '观众7', text: '前面铺垫有点多', likes: 3, timeText: '6小时前' },
              { id: 'c7', author: '观众8', text: '下次讲讲装备吧', likes: 4, timeText: '7小时前' },
            ],
          };
          await onRead?.(w, out[w.id]);
        }
        return out;
      };

      try {
        const res = await collectComments({
          config: cfg,
          db,
          brand: '墨点实验室',
          only: ['bilibili'],
          rootOverride: ${JSON.stringify(targetRoot)},
          drvFactory: () => mockDrv,
          readers: { bilibili: mockReader },
        });
        assert.equal(Boolean(res.noAccounts), false, 'Expected bilibili account for 墨点实验室');
        assert.ok(res.platforms.bilibili && res.platforms.bilibili.files >= 1, 'Expected >=1 written comment file');

        const acctDir = path.join(${JSON.stringify(targetRoot)}, 'comments', 'acct_modian_bilibili');
        const dirMode = fs.statSync(acctDir).mode & 0o777;
        assert.equal(dirMode, 0o700, 'Expected comments account dir mode 0o700, got 0o' + dirMode.toString(8));
        const files = fs.readdirSync(acctDir).filter((f) => f.endsWith('.json'));
        assert.ok(files.length >= 1, 'Expected comment JSON file under ' + acctDir);
        const firstFile = path.join(acctDir, files[0]);
        const fileMode = fs.statSync(firstFile).mode & 0o777;
        assert.equal(fileMode, 0o600, 'Expected comment JSON mode 0o600, got 0o' + fileMode.toString(8));
        const payload = JSON.parse(fs.readFileSync(firstFile, 'utf8'));
        assert.equal(payload.schemaVersion, 'inchwise-comments.v1');
        assert.equal(payload.comments[0].text, "O'Eat & 路线怎么选？有地图吗？");
        console.log(JSON.stringify({ files: res.platforms.bilibili.files, firstFile: path.basename(firstFile) }));
      } finally {
        db.close();
      }
    `, { env: evalEnv }), 0, 'T3-04 collectComments');

    const evalOut = JSON.parse(evalRes.stdout.trim());

    if (ctx.mode !== 'full') {
      const calls = sandbox.readInvocations();
      assert.ok(calls.some((c) => c.args[0] === '--export' && c.args[1] === 'accounts'), 'collectComments must call --export accounts');
      assert.ok(calls.some((c) => c.args[0] === '--export' && c.args[1] === 'account-works'), 'collectComments must call --export account-works');
      return `stub collectComments wrote ${evalOut.files} file(s) (${evalOut.firstFile}, 0600/0700)`;
    }

    const uiRes = assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--verify-ui', '--root', targetRoot], { env: ctx.childEnv, timeoutMs: 180000 }),
      0,
      'T3-04 --verify-ui'
    );
    const ui = JSON.parse(uiRes.stdout);
    assert.equal(ui.ok, true, `T3-04 verify-ui issues: ${JSON.stringify(ui.issues)}`);
    assert.equal(ui.issueCount, 0);
    assert.ok(Array.isArray(ui.workspaceVisualMetrics) && ui.workspaceVisualMetrics.length >= 15);
    const metrics = Object.fromEntries(ui.workspaceVisualMetrics.map((m) => [m.mode, m]));
    assert.ok(metrics['light:insights'] && metrics['light:insights'].boldLabels >= 3, 'Expected light:insights.boldLabels >= 3');
    assert.ok(metrics['dark:insights'], 'Missing dark:insights metrics');
    assert.ok(metrics['compact-light:insights'], 'Missing compact-light:insights metrics');
    assert.ok(ui.modesChecked.filter((m) => m.startsWith('light:integration:')).length >= 10, 'Expected >=10 light:integration:* modes');
    assert.ok(ui.modesChecked.filter((m) => m.startsWith('dark:integration:')).length >= 10, 'Expected >=10 dark:integration:* modes');
    return `live collectComments (${evalOut.files} files) + insights & IntegrationToolsWindow verified`;
  }));

  // T3-05 (full): Multi-brand Toolbar + Status Item + Light/Dark/Compact UI (non-vacuous)
  results.push(await runCheck(ctx, {
    id: 'T3-05-verify-ui-multi-brand-visual-language',
    tier: 3,
    feature: 'F14,F6,F13,R5',
    title: 'Verify --verify-ui layout & VisualLanguage invariants across all 15 workspace modes + >=10 light/dark IntegrationToolsWindow modes',
    requiresFull: true,
  }, async () => {
    const ws = ctx.makeWorkspaceDir('verify-ui');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', ws], { env: ctx.childEnv }), 0, 'seed verify-ui ws');
    const res = assertCmdExit(await runCmd(DIST_BIN_PATH, ['--verify-ui', '--root', ws], { env: ctx.childEnv, timeoutMs: 180000 }), 0, 'Inchwise --verify-ui');
    const report = JSON.parse(res.stdout);
    assert.equal(report.ok, true, `verify-ui reported issues: ${JSON.stringify(report.issues)}`);
    assert.equal(report.issueCount, 0);
    assert.ok(report.viewCount > 50, `Expected viewCount > 50, got ${report.viewCount}`);
    assert.ok(
      Array.isArray(report.workspaceVisualMetrics) && report.workspaceVisualMetrics.length >= 15,
      `Expected >= 15 workspaceVisualMetrics entries, got ${report.workspaceVisualMetrics?.length}`
    );

    const metricsByMode = new Set(report.workspaceVisualMetrics.map((m) => m.mode));
    for (const appTag of ['light', 'dark', 'compact-light']) {
      for (const page of ['inbox', 'schedule', 'insights', 'accounts', 'benchmarks']) {
        const modeTag = `${appTag}:${page}`;
        assert.ok(report.modesChecked.includes(modeTag), `Missing mode in modesChecked: ${modeTag}`);
        assert.ok(metricsByMode.has(modeTag), `Missing mode in workspaceVisualMetrics: ${modeTag}`);
      }
    }
    const lightIntegrationCount = report.modesChecked.filter((m) => m.startsWith('light:integration:')).length;
    const darkIntegrationCount = report.modesChecked.filter((m) => m.startsWith('dark:integration:')).length;
    assert.ok(lightIntegrationCount >= 10, `Expected >=10 light IntegrationToolsWindow modes, got ${lightIntegrationCount}`);
    assert.ok(darkIntegrationCount >= 10, `Expected >=10 dark IntegrationToolsWindow modes, got ${darkIntegrationCount}`);

    for (const m of report.workspaceVisualMetrics) {
      assert.equal(m.borderedContainerNesting, 0, `${m.mode}: borderedContainerNesting=${m.borderedContainerNesting}`);
      assert.ok(m.filledBadgeGroups <= 1, `${m.mode}: filledBadgeGroups=${m.filledBadgeGroups}`);
      assert.ok(m.boldLabels <= 3, `${m.mode}: boldLabels=${m.boldLabels}`);
      assert.ok(m.primaryButtons <= 1, `${m.mode}: primaryButtons=${m.primaryButtons}`);
    }
    return `verify-ui passed (${report.modesChecked.length} modes, ${report.workspaceVisualMetrics.length} metrics, ${report.viewCount} views)`;
  }));

  return results;
}
