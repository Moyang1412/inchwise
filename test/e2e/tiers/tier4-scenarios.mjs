import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import {
  DIST_APP_PATH,
  DIST_BIN_PATH,
  FIXTURES_DIR,
  PROJECT_ROOT,
  assertCmdExit,
  captureRealStateSet,
  captureStateFingerprint,
  compareStateFingerprints,
  fileSize,
  isValidPngHeader,
  localDayOffset,
  runCheck,
  runCmd,
} from '../lib/harness.mjs';
import {
  createSidecarSandbox,
  runSidecarHub,
  runSidecarNodeEval,
} from '../lib/sidecar-sandbox.mjs';

export async function runTier4(ctx, { realStateBefore }) {
  const results = [];
  const repoSidecarConfig = path.join(PROJECT_ROOT, 'sidecar', 'config.json');
  const repoSidecarBefore = captureStateFingerprint(repoSidecarConfig);

  // Scenario 1 (static & full): Full continuous static + Sidecar isolation gate
  results.push(await runCheck(ctx, {
    id: 'T4-S1-static-sidecar-isolation-gate',
    tier: 4,
    feature: 'F4,F9,F13,F15,R5,R6',
    title: 'Scenario 1: Full continuous static lint & isolated Sidecar CLI/HTTP gate',
  }, async () => {
    const lintRes = assertCmdExit(await runCmd('bash', [path.join(PROJECT_ROOT, 'macos', 'lint.sh')], { env: ctx.childEnv }), 0, 'S1 lint.sh');
    assert.match(lintRes.stdout, /\[lint\] PASS/);

    const sidecarEnv = {
      ...ctx.childEnv,
      INCHWISE_BIN: ctx.mode === 'full' ? DIST_BIN_PATH : path.join(ctx.runRoot, 'nonexistent-inchwise-static-mode'),
    };
    delete sidecarEnv.INCHWISE_ROOT;
    delete sidecarEnv.SIDECAR_CONFIG;
    assertCmdExit(await runCmd('npm', ['test'], { cwd: path.join(PROJECT_ROOT, 'sidecar'), env: sidecarEnv, timeoutMs: 120000 }), 0, 'S1 sidecar npm test');

    const missingSandbox = createSidecarSandbox(ctx, { missingInchwiseBin: true });
    const docRes = assertCmdExit(await runSidecarHub(missingSandbox, ['doctor']), 0, 'S1 doctor');
    assert.match(docRes.stdout, /没读到积微的账号列表/);

    const stubSandbox = createSidecarSandbox(ctx);
    const previewRes = assertCmdExit(await runSidecarHub(stubSandbox, ['widget-preview']), 0, 'S1 widget-preview');
    assert.equal(JSON.parse(previewRes.stdout).activeOnly, true);

    const repoSidecarAfter = captureStateFingerprint(repoSidecarConfig);
    assert.equal(repoSidecarAfter.sha256, repoSidecarBefore.sha256, 'Static gate modified repo sidecar/config.json!');
    return 'Scenario 1 passed (lint + sidecar + sandbox + config invariance)';
  }));

  // Scenario 2 (full): Signed Universal App verification
  results.push(await runCheck(ctx, {
    id: 'T4-S2-signed-universal-app',
    tier: 4,
    feature: 'F1-F15,R1-R5',
    title: 'Scenario 2: Signed Universal App verification (codesign, lipo arm64+x86_64, otool, lint --bundle)',
    requiresFull: true,
  }, async () => {
    assert.ok(fs.existsSync(DIST_APP_PATH), `Missing ${DIST_APP_PATH}`);
    assertCmdExit(await runCmd('codesign', ['--verify', '--deep', '--strict', DIST_APP_PATH], { env: ctx.childEnv }), 0, 'S2 codesign');
    const lipo = assertCmdExit(await runCmd('lipo', ['-archs', DIST_BIN_PATH], { env: ctx.childEnv }), 0, 'S2 lipo');
    const archs = lipo.stdout.trim().split(/\s+/);
    assert.ok(archs.includes('arm64') && archs.includes('x86_64'), `Expected arm64 + x86_64, got ${lipo.stdout}`);
    const otool = assertCmdExit(await runCmd('otool', ['-L', DIST_BIN_PATH], { env: ctx.childEnv }), 0, 'S2 otool');
    assert.equal(/DeepSeek|WebKit|127\.0\.0\.1/.test(otool.stdout), false, 'Forbidden dylib link found');
    const lintBundle = assertCmdExit(
      await runCmd('bash', [path.join(PROJECT_ROOT, 'macos', 'lint.sh'), '--bundle', DIST_APP_PATH], { env: ctx.childEnv }),
      0,
      'S2 lint --bundle'
    );
    assert.match(lintBundle.stdout, /\[lint\] PASS/);
    return `Scenario 2 passed (${archs.join('+')})`;
  }));

  // Scenario 3 (full): Native self-test & integration mock pipeline
  results.push(await runCheck(ctx, {
    id: 'T4-S3-native-selftest-and-integrations',
    tier: 4,
    feature: 'F1-F15,R1-R5',
    title: 'Scenario 3: Native --self-test, --self-test-integrations, and macos/test-native.sh',
    requiresFull: true,
  }, async () => {
    const st = assertCmdExit(await runCmd(DIST_BIN_PATH, ['--self-test'], { env: ctx.childEnv, timeoutMs: 180000 }), 0, 'S3 --self-test');
    assert.match(st.stdout, /Self-test passed:/);
    const sti = assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--self-test-integrations'], { env: ctx.childEnv, timeoutMs: 180000 }),
      0,
      'S3 --self-test-integrations'
    );
    assert.match(sti.stdout, /Integration self-test passed:/);
    const tn = assertCmdExit(
      await runCmd('bash', [path.join(PROJECT_ROOT, 'macos', 'test-native.sh')], { env: ctx.childEnv, timeoutMs: 240000 }),
      0,
      'S3 test-native.sh'
    );
    assert.match(tn.stdout, /native-suite: PASS/);
    return 'Scenario 3 passed';
  }));

  // Scenario 4 (full): Cross-process Sidecar <-> Native App + HTTP widget + SHA-256 invariance
  results.push(await runCheck(ctx, {
    id: 'T4-S4-cross-process-sidecar-widget',
    tier: 4,
    feature: 'F2,F4,F9,F14',
    title: 'Scenario 4: Cross-process Sidecar <-> isolated Native App pipeline, HTTP 200/401/405/410, and SHA-256 invariance',
    requiresFull: true,
  }, async () => {
    const ws = ctx.makeWorkspaceDir('s4-cross');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', ws], { env: ctx.childEnv }), 0, 'S4 seed');
    const today = localDayOffset(0);
    const yesterday = localDayOffset(-1);
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['account', 'snapshot', 'add', '--account', 'acct_modian_bilibili', '--date', yesterday, '--followers', '10000', '--source', 'browser:modian', '--root', ws], { env: ctx.childEnv }), 0, 'S4 snap1');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['account', 'snapshot', 'add', '--account', 'acct_modian_bilibili', '--date', today, '--followers', '10500', '--source', 'browser:modian', '--root', ws], { env: ctx.childEnv }), 0, 'S4 snap2');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['account', 'snapshot', 'add', '--account', 'acct_modian_youtube', '--date', today, '--followers', '888888', '--source', 'agent:s4-probe', '--root', ws], { env: ctx.childEnv }), 0, 'S4 pending');

    const fpBefore = captureStateFingerprint(path.join(ws, 'state.json'));

    const sandbox = createSidecarSandbox(ctx);
    const liveEnv = { ...sandbox.env, INCHWISE_BIN: DIST_BIN_PATH, INCHWISE_ROOT: ws };
    const cfgObj = JSON.parse(fs.readFileSync(sandbox.configPath, 'utf8'));
    cfgObj.inchwiseBin = DIST_BIN_PATH;
    cfgObj.inchwiseRoot = ws;
    fs.writeFileSync(sandbox.configPath, JSON.stringify(cfgObj, null, 2), 'utf8');

    const preview = JSON.parse(assertCmdExit(
      await runSidecarHub(sandbox, ['widget-preview'], { env: liveEnv }),
      0,
      'S4 widget-preview'
    ).stdout);
    assert.equal(preview.activeOnly, true);
    assert.equal(preview.totalFollowers, 10500);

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
        const tok = encodeURIComponent(${JSON.stringify(sandbox.widgetToken)});
        const r200 = await fetch(srv.url + '/api/widget?t=' + tok);
        assert.equal(r200.status, 200);
        const data = await r200.json();
        assert.equal(data.totalFollowers, 10500);
        assert.equal((await fetch(srv.url + '/api/widget?t=bad')).status, 401);
        assert.equal((await fetch(srv.url + '/api/widget?t=' + tok, { method: 'POST', body: '{}' })).status, 405);
        assert.equal((await fetch(srv.url + '/api/widget/code?t=' + tok)).status, 410);
        console.log(JSON.stringify({ totalFollowers: data.totalFollowers }));
      } finally {
        srv.server.closeAllConnections?.();
        await new Promise((resolve) => srv.server.close(resolve));
      }
    `, { env: liveEnv }), 0, 'S4 widget-server eval');
    assert.equal(JSON.parse(evalRes.stdout.trim()).totalFollowers, 10500);

    const fpAfter = captureStateFingerprint(path.join(ws, 'state.json'));
    assert.equal(fpAfter.sha256, fpBefore.sha256, 'S4 read-only queries mutated workspace state.json');
    return 'Scenario 4 passed';
  }));

  // Scenario 5 (static stub + full real): Multi-brand & TikTok/WeChat Channels onboarding CLI workflow
  results.push(await runCheck(ctx, {
    id: 'T4-S5-multi-brand-tiktok-channels-onboarding',
    tier: 4,
    feature: 'F2,F3,F4,F6,F7,F9,F14',
    title: ctx.mode === 'full'
      ? 'Scenario 5: Live multi-brand & TikTok/WeChat Channels onboarding + Sidecar ensureBrandProfile (9335+)'
      : 'Scenario 5: Stubbed multi-brand & TikTok/WeChat Channels onboarding CLI workflow',
  }, async () => {
    const importFixturePath = path.join(FIXTURES_DIR, 'accounts-import.json');
    const importFixture = JSON.parse(fs.readFileSync(importFixturePath, 'utf8'));
    assert.ok(Array.isArray(importFixture.snapshots) && importFixture.snapshots.length === 2);

    if (ctx.mode !== 'full') {
      // Static stub workflow
      const sandbox = createSidecarSandbox(ctx);
      const snapRes = assertCmdExit(await runCmd(sandbox.stubBinPath, [
        'account', 'snapshot', 'add',
        '--account', 'acct_brand_alpha_tiktok',
        '--date', '2026-11-25',
        '--followers', '4567',
        '--source', 'browser:brand-tiktok-1',
        '--root', sandbox.workspaceDir,
      ], { env: sandbox.env }), 0, 'S5 stub snapshot add');
      const snapJson = JSON.parse(snapRes.stdout);
      assert.equal(snapJson.ok, true);
      assert.equal(snapJson.status, 'active');

      const preview = JSON.parse(assertCmdExit(await runSidecarHub(sandbox, ['widget-preview']), 0, 'S5 stub widget-preview').stdout);
      const alpha = preview.brands.find((b) => b.brand === '品牌组合测试');
      assert.ok(alpha && alpha.platforms.some((p) => p.platform === 'TikTok'));
      return 'Scenario 5 static stub passed (TikTok + Channels multi-brand)';
    }

    // Full mode real CLI + Sidecar ensureBrandProfile workflow
    const ws = ctx.makeWorkspaceDir('s5-real');
    fs.copyFileSync(path.join(FIXTURES_DIR, 'tiktok-channels-seed-state.json'), path.join(ws, 'state.json'));
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', ws], { env: ctx.childEnv }), 0, 'S5 migrate & seed-extended');

    const impRes = assertCmdExit(await runCmd(DIST_BIN_PATH, [
      'account', 'import',
      '--file', importFixturePath,
      '--source', 'browser:modian',
      '--root', ws,
    ], { env: ctx.childEnv }), 0, 'S5 account import');
    const impJson = JSON.parse(impRes.stdout);
    assert.equal(impJson.ok, true);
    assert.equal(impJson.imported, 2);
    assert.equal(impJson.status, 'active');

    const sandbox = createSidecarSandbox(ctx);
    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const provRes = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import assert from 'node:assert/strict';
      import { ensureBrandProfile } from ${JSON.stringify(cfgUrl)};
      const out = await ensureBrandProfile('品牌组合测试', {
        configPath: ${JSON.stringify(sandbox.configPath)},
        supportRoot: ${JSON.stringify(sandbox.supportDir)},
      });
      assert.equal(out.created, true);
      assert.match(out.profile.key, /^[a-z0-9-]{1,40}$/);
      assert.ok(out.profile.chromePort >= 9335, 'Expected chromePort >= 9335, got ' + out.profile.chromePort);
      console.log(JSON.stringify({ key: out.profile.key, chromePort: out.profile.chromePort }));
    `), 0, 'S5 ensureBrandProfile');
    const profile = JSON.parse(provRes.stdout.trim());

    const snapRes = assertCmdExit(await runCmd(DIST_BIN_PATH, [
      'account', 'snapshot', 'add',
      '--account', 'acct_brand_alpha_tiktok',
      '--date', '2026-11-25',
      '--followers', '4567',
      '--source', `browser:${profile.key}`,
      '--root', ws,
    ], { env: ctx.childEnv }), 0, `S5 browser:${profile.key}`);
    const snapJson = JSON.parse(snapRes.stdout);
    assert.equal(snapJson.ok, true);
    assert.equal(snapJson.status, 'active');

    const accountsExport = JSON.parse(assertCmdExit(await runCmd(DIST_BIN_PATH, ['--export', 'accounts', '--root', ws], { env: ctx.childEnv }), 0, 'S5 --export accounts').stdout);
    assert.equal(accountsExport.ok, true);
    assert.ok(accountsExport.accounts.some((a) => a.platform === 'TikTok'), 'S5 --export accounts missing TikTok');
    assert.ok(accountsExport.accounts.some((a) => a.platform === '视频号'), 'S5 --export accounts missing 视频号');

    const widgetExport = JSON.parse(assertCmdExit(await runCmd(DIST_BIN_PATH, ['--export', 'widget-summary', '--root', ws], { env: ctx.childEnv }), 0, 'S5 --export widget-summary').stdout);
    assert.equal(widgetExport.activeOnly, true);
    assert.ok(widgetExport.totalFollowers >= 4567 + 3456 + 1890, `Expected totalFollowers >= 9913, got ${widgetExport.totalFollowers}`);
    const alphaBrand = (widgetExport.brands || []).find((b) => b.brand === '品牌组合测试');
    assert.ok(alphaBrand, 'Expected 品牌组合测试 in widget-summary');
    const alphaTikTok = (alphaBrand.platforms || []).find((p) => p.platform === 'TikTok');
    assert.ok(alphaTikTok && alphaTikTok.followers === 4567, 'Expected 品牌组合测试 TikTok followers === 4567');

    return `Scenario 5 full passed (profile=${profile.key}:${profile.chromePort}, imported=${impJson.imported}, totalFollowers=${widgetExport.totalFollowers})`;
  }));

  // Scenario 6 (full): Visual regression & snapshot E2E
  results.push(await runCheck(ctx, {
    id: 'T4-S6-visual-regression-snapshots',
    tier: 4,
    feature: 'F1-F14,R5,R6',
    title: 'Scenario 6: Visual regression (--dump-snapshots PNGs across 4 appearances + --verify-ui seeded assertions)',
    requiresFull: true,
  }, async () => {
    const ws = ctx.makeWorkspaceDir('s6-seeded');
    const shots = ctx.makeTempDir('s6-shots');
    const env = { ...ctx.childEnv, INCHWISE_SNAPSHOT_SEED_WORKS: '1' };
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--dump-snapshots', shots, '--root', ws], { env, timeoutMs: 240000 }), 0, 'S6 --dump-snapshots');

    const requiredPages = ['01-inbox.png', '04-schedule.png', '05-insights.png', '07-accounts.png', '08-benchmarks.png'];
    for (const subdir of ['', 'dark', 'compact-light', 'contrast-light']) {
      for (const file of requiredPages) {
        const target = subdir ? path.join(shots, subdir, file) : path.join(shots, file);
        assert.ok(fs.existsSync(target), `Missing snapshot ${target}`);
        assert.ok(isValidPngHeader(target), `Invalid PNG header in ${target}`);
        assert.ok(fileSize(target) > 1024, `Snapshot too small (${fileSize(target)} bytes): ${target}`);
      }
    }

    const uiRes = assertCmdExit(await runCmd(DIST_BIN_PATH, ['--verify-ui', '--root', ws], { env: ctx.childEnv, timeoutMs: 180000 }), 0, 'S6 --verify-ui');
    const ui = JSON.parse(uiRes.stdout);
    assert.equal(ui.ok, true, `S6 verify-ui issues: ${JSON.stringify(ui.issues)}`);
    assert.equal(ui.issueCount, 0);
    const metrics = Object.fromEntries((ui.workspaceVisualMetrics || []).map((m) => [m.mode, m]));
    assert.ok(metrics['light:insights'] && metrics['light:insights'].boldLabels >= 3, 'Expected seeded light:insights.boldLabels >= 3');
    assert.ok(ui.modesChecked.some((m) => m.startsWith('light:integration:')));
    assert.ok(ui.modesChecked.some((m) => m.startsWith('dark:integration:')));
    return `Scenario 6 passed (${ui.modesChecked.length} modes, snapshots verified across 4 appearances)`;
  }));

  // Scenario 7 (full): Crash recovery & state resilience
  results.push(await runCheck(ctx, {
    id: 'T4-S7-crash-recovery-resilience',
    tier: 4,
    feature: 'F10,F15,R6',
    title: 'Scenario 7: Corrupt state backup recovery & pending-commit.json atomic idempotency',
    requiresFull: true,
  }, async () => {
    const corruptWs = ctx.makeWorkspaceDir('s7-corrupt');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', corruptWs], { env: ctx.childEnv }), 0, 'S7 seed corrupt');
    fs.mkdirSync(path.join(corruptWs, 'backups'), { recursive: true });
    fs.copyFileSync(path.join(corruptWs, 'state.json'), path.join(corruptWs, 'backups', 'state-good.json'));
    fs.writeFileSync(path.join(corruptWs, 'state.json'), '{corrupt', 'utf8');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', corruptWs], { env: ctx.childEnv }), 0, 'S7 recover corrupt');
    assert.ok(fs.readdirSync(corruptWs).some((n) => n.startsWith('corrupt-')));
    assert.ok(JSON.parse(fs.readFileSync(path.join(corruptWs, 'state.json'), 'utf8')).accounts.length > 0);

    const pendingWs = ctx.makeWorkspaceDir('s7-pending');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', pendingWs], { env: ctx.childEnv }), 0, 'S7 seed pending');
    const meta = JSON.parse(fs.readFileSync(path.join(pendingWs, 'state.json'), 'utf8')).coreMeta;
    fs.writeFileSync(path.join(pendingWs, 'pending-commit.json'), JSON.stringify({
      afterHash: meta.stateHash,
      event: { id: 'evt:s7-crash', revision: meta.revision, action: 's7_recovery' },
      receipt: { id: 'rcpt:s7-crash', kind: 'receipt', status: 'accepted', revision: meta.revision, afterHash: meta.stateHash, idempotencyKey: 's7-idem' },
    }), 'utf8');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', pendingWs], { env: ctx.childEnv }), 0, 'S7 replay #1');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', pendingWs], { env: ctx.childEnv }), 0, 'S7 replay #2');
    assert.equal(fs.existsSync(path.join(pendingWs, 'pending-commit.json')), false);
    const events = fs.readFileSync(path.join(pendingWs, 'events.ndjson'), 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
    assert.equal(events.filter((e) => e.id === 'evt:s7-crash').length, 1);
    return 'Scenario 7 passed';
  }));

  // Scenario 8 (static safety/cleanup + full complete): Delivery hygiene & real user data safety audit
  results.push(await runCheck(ctx, {
    id: 'T4-S8-delivery-hygiene-and-real-data-safety',
    tier: 4,
    feature: 'F14,F15,R4.3,R6',
    title: ctx.mode === 'full'
      ? 'Scenario 8: Full delivery hygiene (MediaWorkbench* absent, config.json & toolbar clean) + real state.json SHA-256 invariance'
      : 'Scenario 8: Real state.json SHA-256 invariance, repo sidecar/config.json invariance & runRoot isolation audit',
  }, () => {
    // Always verify real user state SHA-256 invariance and repo config invariance
    const realStateNow = captureRealStateSet(ctx.realHome);
    const cmp = compareStateFingerprints(realStateBefore, realStateNow);
    assert.equal(cmp.ok, true, `Real user state changed during E2E run: ${cmp.diffs.join('; ')}`);

    const repoSidecarNow = captureStateFingerprint(repoSidecarConfig);
    assert.equal(repoSidecarNow.sha256, repoSidecarBefore.sha256, 'Repo sidecar/config.json was modified');

    assert.ok(ctx.runRootBasename.startsWith('inchwise-e2e-'), 'runRoot must use deterministic inchwise-e2e-* prefix');

    if (ctx.mode === 'full') {
      const buildDir = path.join(PROJECT_ROOT, 'macos', '.build');
      if (fs.existsSync(buildDir)) {
        const stale = fs.readdirSync(buildDir).filter((n) => n.startsWith('MediaWorkbench'));
        assert.equal(stale.length, 0, `Legacy MediaWorkbench* artifacts present: ${stale.join(', ')}`);
      }
      const cfgRaw = fs.readFileSync(repoSidecarConfig, 'utf8');
      const cfg = JSON.parse(cfgRaw);
      assert.notEqual(cfg.web?.name, 'CutLoom', 'sidecar/config.json web.name still raw CutLoom');
      assert.equal(cfgRaw.includes('CutLoomSidecar'), false, 'sidecar/config.json still contains CutLoomSidecar');
      const toolbarSrc = fs.readFileSync(path.join(PROJECT_ROOT, 'macos', 'UI', 'MainSplitViewController+Toolbar.swift'), 'utf8');
      assert.equal(toolbarSrc.includes('UUID().uuidString'), false, 'MainSplitViewController+Toolbar.swift still uses UUID().uuidString');
    }

    return `Scenario 8 passed (mode=${ctx.mode}, realStateUnchanged=true)`;
  }));

  return results;
}
