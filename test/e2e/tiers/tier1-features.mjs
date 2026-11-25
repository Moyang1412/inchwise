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
  runCheck,
  runCmd,
} from '../lib/harness.mjs';
import {
  createSidecarSandbox,
  runSidecarHub,
  runSidecarNodeEval,
} from '../lib/sidecar-sandbox.mjs';

export async function runTier1(ctx) {
  const results = [];

  results.push(await runCheck(ctx, {
    id: 'T1-lint-sh',
    tier: 1,
    feature: 'F13,F15,R5',
    title: 'Run macos/lint.sh static guardrails',
  }, async () => {
    const res = assertCmdExit(await runCmd('bash', [path.join(PROJECT_ROOT, 'macos', 'lint.sh')], { env: ctx.childEnv }), 0, 'macos/lint.sh');
    assert.match(res.stdout, /\[lint\] PASS/);
    return 'lint.sh PASS';
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-sidecar-npm-test',
    tier: 1,
    feature: 'F4,F9,F15',
    title: ctx.mode === 'full' ? 'Run sidecar npm test against built Inchwise.app (0 skipped)' : 'Run sidecar npm test in static mode (INCHWISE_BIN disabled)',
  }, async () => {
    const sidecarEnv = {
      ...ctx.childEnv,
      INCHWISE_BIN: ctx.mode === 'full' ? DIST_BIN_PATH : path.join(ctx.runRoot, 'nonexistent-inchwise-static-mode'),
    };
    delete sidecarEnv.INCHWISE_ROOT;
    delete sidecarEnv.SIDECAR_CONFIG;
    const res = assertCmdExit(
      await runCmd('npm', ['test'], { cwd: path.join(PROJECT_ROOT, 'sidecar'), env: sidecarEnv, timeoutMs: 120000 }),
      0,
      'sidecar npm test'
    );
    const combined = `${res.stdout}\n${res.stderr}`;
    const failMatch = combined.match(/fail\s+(\d+)/i);
    if (failMatch) assert.equal(Number(failMatch[1]), 0, `Sidecar tests had failures:\n${combined}`);
    if (ctx.mode === 'full') {
      const skipMatch = combined.match(/skipped\s+(\d+)/i);
      assert.ok(skipMatch, `Expected node --test skipped summary in output:\n${combined}`);
      assert.equal(Number(skipMatch[1]), 0, `Full mode requires 0 skipped sidecar tests, got ${skipMatch[1]}`);
    }
    return `sidecar npm test passed (${ctx.mode})`;
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-sidecar-opaque-doctor',
    tier: 1,
    feature: 'F4',
    title: 'Sidecar hub.mjs doctor handles missing INCHWISE_BIN gracefully without Chrome',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx, { missingInchwiseBin: true });
    const res = assertCmdExit(await runSidecarHub(sandbox, ['doctor', '--brand', '墨点实验室']), 0, 'hub.mjs doctor');
    assert.match(res.stdout, /没读到积微的账号列表，这次没有检查登录/);
    assert.equal(sandbox.readInvocations().length, 0);
    return 'doctor graceful accountsUnknown';
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-sidecar-opaque-login',
    tier: 1,
    feature: 'F3,F4',
    title: 'Sidecar hub.mjs login executes cleanly in isolated sandbox with stub INCHWISE_BIN',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx, {
      stubAccounts: { ok: true, accounts: [] },
    });
    const res = assertCmdExit(await runSidecarHub(sandbox, ['login', '--brand', '墨点实验室']), 0, 'hub.mjs login');
    assert.match(res.stdout, /没有打开登录页/);
    const calls = sandbox.readInvocations();
    assert.equal(calls.length, 1);
    assert.deepEqual(calls[0].args, ['--export', 'accounts', '--root', sandbox.workspaceDir]);
    return 'hub.mjs login isolated & verified';
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-sidecar-opaque-widget-preview',
    tier: 1,
    feature: 'F4,F6,F9',
    title: 'Sidecar hub.mjs widget-preview outputs active multi-brand summary via stub INCHWISE_BIN',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx);
    const res = assertCmdExit(await runSidecarHub(sandbox, ['widget-preview']), 0, 'hub.mjs widget-preview');
    const summary = JSON.parse(res.stdout);
    assert.equal(summary.activeOnly, true);
    assert.equal(summary.totalFollowers, 19567);
    assert.ok(Array.isArray(summary.brands) && summary.brands.length === 2);
    const calls = sandbox.readInvocations();
    assert.ok(calls.some((c) => c.args[0] === '--export' && c.args[1] === 'widget-summary' && c.args.includes(sandbox.workspaceDir)));
    return `widget-preview totalFollowers=${summary.totalFollowers}`;
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-sidecar-config-legacy-compat',
    tier: 1,
    feature: 'F4,F15',
    title: 'Sidecar config.mjs loads legacy CutLoom config under isolated INCHWISE_SUPPORT',
  }, async () => {
    const legacyConfig = JSON.parse(fs.readFileSync(path.join(FIXTURES_DIR, 'legacy-cutloom-config.json'), 'utf8'));
    const sandbox = createSidecarSandbox(ctx, { baseConfig: legacyConfig });
    // Copy raw legacy fixture directly as SIDECAR_CONFIG (without overriding web.name or cutloomBin/Root)
    fs.writeFileSync(sandbox.configPath, JSON.stringify(legacyConfig, null, 2), 'utf8');
    const env = { ...sandbox.env };
    delete env.INCHWISE_BIN;
    delete env.INCHWISE_ROOT;
    const res = assertCmdExit(await runCmd(
      process.execPath,
      [
        '--input-type=module',
        '-e',
        `import { loadConfig } from './src/config.mjs';
const cfg = loadConfig();
console.log(JSON.stringify({
  webName: cfg.web.name,
  inchwiseBin: cfg.inchwiseBin,
  inchwiseRoot: cfg.inchwiseRoot,
  modianDir: cfg.profiles['墨点实验室'].userDataDir,
  modianPort: cfg.profiles['墨点实验室'].chromePort,
  moyangPort: cfg.profiles['莫扬Moyang'].chromePort,
}));`,
      ],
      { cwd: path.join(PROJECT_ROOT, 'sidecar'), env }
    ), 0, 'config.mjs legacy compat');
    const out = JSON.parse(res.stdout.trim());
    assert.equal(out.webName, '积微');
    assert.equal(out.inchwiseBin, '/tmp/nonexistent-cutloom-bin');
    assert.equal(out.inchwiseRoot, '/tmp/legacy-cutloom-root');
    assert.equal(out.modianPort, 9333);
    assert.equal(out.moyangPort, 9334);
    assert.ok(
      out.modianDir.startsWith(sandbox.homeDir) || out.modianDir.startsWith(sandbox.supportDir),
      `Expected isolated homeDir/supportDir prefix, got ${out.modianDir}`
    );
    return 'legacy CutLoom config normalized cleanly';
  }));

  // --- Full-mode checks (dist-next/Inchwise.app + post-M4 codebase) ---

  results.push(await runCheck(ctx, {
    id: 'T1-bundle-lint',
    tier: 1,
    feature: 'F13,F15',
    title: 'Run macos/lint.sh --bundle dist-next/Inchwise.app',
    requiresFull: true,
  }, async () => {
    assert.ok(fs.existsSync(DIST_APP_PATH), `Missing app bundle at ${DIST_APP_PATH}`);
    const res = assertCmdExit(
      await runCmd('bash', [path.join(PROJECT_ROOT, 'macos', 'lint.sh'), '--bundle', DIST_APP_PATH], { env: ctx.childEnv }),
      0,
      'macos/lint.sh --bundle'
    );
    assert.match(res.stdout, /\[lint\] PASS/);
    return 'lint --bundle PASS';
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-bundle-codesign',
    tier: 1,
    feature: 'R6',
    title: 'Verify codesign --verify --deep --strict dist-next/Inchwise.app',
    requiresFull: true,
  }, async () => {
    assertCmdExit(await runCmd('codesign', ['--verify', '--deep', '--strict', DIST_APP_PATH], { env: ctx.childEnv }), 0, 'codesign --verify');
    return 'codesign strict verified';
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-bundle-lipo',
    tier: 1,
    feature: 'R6',
    title: 'Verify universal binary architectures (arm64 + x86_64) via lipo -archs',
    requiresFull: true,
  }, async () => {
    const res = assertCmdExit(await runCmd('lipo', ['-archs', DIST_BIN_PATH], { env: ctx.childEnv }), 0, 'lipo -archs');
    const archs = res.stdout.trim().split(/\s+/);
    assert.ok(archs.includes('arm64') && archs.includes('x86_64'), `Expected arm64 & x86_64, got: ${res.stdout.trim()}`);
    return archs.join(' ');
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-bundle-otool',
    tier: 1,
    feature: 'R5,R6',
    title: 'Verify otool -L has no forbidden runtime links (DeepSeek|WebKit|127.0.0.1)',
    requiresFull: true,
  }, async () => {
    const res = assertCmdExit(await runCmd('otool', ['-L', DIST_BIN_PATH], { env: ctx.childEnv }), 0, 'otool -L');
    assert.equal(/DeepSeek|WebKit|127\.0\.0\.1/.test(res.stdout), false, `Forbidden dylib/link found:\n${res.stdout}`);
    return 'otool -L clean';
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-native-self-test',
    tier: 1,
    feature: 'F1-F15',
    title: 'Run Inchwise --self-test under isolated HOME',
    requiresFull: true,
  }, async () => {
    const res = assertCmdExit(await runCmd(DIST_BIN_PATH, ['--self-test'], { env: ctx.childEnv, timeoutMs: 180000 }), 0, 'Inchwise --self-test');
    assert.match(res.stdout, /Self-test passed:/);
    return res.stdout.trim().split('\n').at(-1);
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-native-self-test-integrations',
    tier: 1,
    feature: 'F3,F7,F8,F11,F12',
    title: 'Run Inchwise --self-test-integrations under isolated HOME',
    requiresFull: true,
  }, async () => {
    const res = assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--self-test-integrations'], { env: ctx.childEnv, timeoutMs: 180000 }),
      0,
      'Inchwise --self-test-integrations'
    );
    assert.match(res.stdout, /Integration self-test passed:/);
    return res.stdout.trim().split('\n').at(-1);
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-native-test-script',
    tier: 1,
    feature: 'F1-F15,R6',
    title: 'Run bash macos/test-native.sh under isolated HOME & TMPDIR',
    requiresFull: true,
  }, async () => {
    const res = assertCmdExit(
      await runCmd('bash', [path.join(PROJECT_ROOT, 'macos', 'test-native.sh')], { env: ctx.childEnv, timeoutMs: 240000 }),
      0,
      'macos/test-native.sh'
    );
    assert.match(res.stdout, /native-suite: PASS/);
    return 'macos/test-native.sh PASS';
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-native-verify-ui',
    tier: 1,
    feature: 'F1-F14,R5',
    title: 'Run Inchwise --verify-ui --root <mktemp -d> and assert issueCount=0 & >=15 workspace metrics',
    requiresFull: true,
  }, async () => {
    const ws = ctx.makeWorkspaceDir('t1-verify-ui');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', ws], { env: ctx.childEnv }), 0, 'seed t1 verify-ui ws');
    const res = assertCmdExit(
      await runCmd(DIST_BIN_PATH, ['--verify-ui', '--root', ws], { env: ctx.childEnv, timeoutMs: 180000 }),
      0,
      'Inchwise --verify-ui'
    );
    const report = JSON.parse(res.stdout);
    assert.equal(report.ok, true, `verify-ui issues: ${JSON.stringify(report.issues)}`);
    assert.equal(report.issueCount, 0);
    assert.ok(report.viewCount > 50, `Expected viewCount > 50, got ${report.viewCount}`);
    assert.ok(
      Array.isArray(report.workspaceVisualMetrics) && report.workspaceVisualMetrics.length >= 15,
      `Expected >= 15 workspaceVisualMetrics, got ${report.workspaceVisualMetrics?.length}`
    );
    return `verify-ui passed (${report.viewCount} views, ${report.workspaceVisualMetrics.length} metrics)`;
  }));

  results.push(await runCheck(ctx, {
    id: 'T1-post-m4-structural-contracts',
    tier: 1,
    feature: 'F5,F6,F9,F14,F15',
    title: 'Verify post-M4 structural contracts (MediaWorkbench* absent, F5 dev cleanup, config.json clean, Toolbar fixed ID, TikTok enabled)',
    requiresFull: true,
  }, async () => {
    // 1. macos/.build/MediaWorkbench* absent
    const buildDir = path.join(PROJECT_ROOT, 'macos', '.build');
    if (fs.existsSync(buildDir)) {
      const legacyBins = fs.readdirSync(buildDir).filter((name) => name.startsWith('MediaWorkbench'));
      assert.equal(legacyBins.length, 0, `Legacy MediaWorkbench artifacts still exist in macos/.build/: ${legacyBins.join(', ')}`);
    }

    // 2. sidecar/config.json clean of raw CutLoom web.name / CutLoomSidecar
    const cfgRaw = fs.readFileSync(path.join(PROJECT_ROOT, 'sidecar', 'config.json'), 'utf8');
    const cfgObj = JSON.parse(cfgRaw);
    assert.notEqual(cfgObj.web?.name, 'CutLoom', 'sidecar/config.json web.name must not be raw CutLoom');
    assert.equal(cfgRaw.includes('CutLoomSidecar'), false, 'sidecar/config.json still references CutLoomSidecar');

    // 3. F5 dev-only button & 602666692 hardcode removed
    const sidecarViewSrc = fs.readFileSync(path.join(PROJECT_ROOT, 'macos', 'UI', 'AccountsWorkspaceView+Sidecar.swift'), 'utf8');
    assert.equal(sidecarViewSrc.includes('补齐视频号 / X / Instagram'), false, 'AccountsWorkspaceView+Sidecar.swift still contains 补齐视频号 / X / Instagram');
    assert.equal(sidecarViewSrc.includes('补齐视频号'), false, 'AccountsWorkspaceView+Sidecar.swift still contains 补齐视频号');

    const refreshCoordSrc = fs.readFileSync(path.join(PROJECT_ROOT, 'macos', 'Services', 'FollowerRefreshCoordinator.swift'), 'utf8');
    assert.equal(refreshCoordSrc.includes('602666692'), false, 'FollowerRefreshCoordinator.swift still contains 602666692 hardcode');

    // 4. MainSplitViewController+Toolbar.swift has no UUID().uuidString
    const toolbarSrc = fs.readFileSync(path.join(PROJECT_ROOT, 'macos', 'UI', 'MainSplitViewController+Toolbar.swift'), 'utf8');
    assert.equal(toolbarSrc.includes('UUID().uuidString'), false, 'MainSplitViewController+Toolbar.swift still uses UUID().uuidString');

    // 5. AccountRecord.supportedPlatforms contains "TikTok"
    const accountModelsSrc = fs.readFileSync(path.join(PROJECT_ROOT, 'macos', 'Core', 'AccountModels.swift'), 'utf8');
    assert.match(accountModelsSrc, /supportedPlatforms(?:\s*:\s*\[String\])?\s*=\s*\[[^\]]*"TikTok"/);

    // 6. Sidecar config.mjs, inchwise-bridge.mjs & followers.mjs support tiktok
    const sandbox = createSidecarSandbox(ctx);
    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const bridgeUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'inchwise-bridge.mjs')).href;
    const followersUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'followers.mjs')).href;
    const sidecarRes = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import { ALL_PLATFORMS, SLUG_TO_CN, LOGIN_PAGES } from ${JSON.stringify(cfgUrl)};
      import { platformSlug } from ${JSON.stringify(bridgeUrl)};
      import { followerCollectors } from ${JSON.stringify(followersUrl)};
      console.log(JSON.stringify({
        hasAll: ALL_PLATFORMS.includes('tiktok'),
        cn: SLUG_TO_CN.tiktok || null,
        loginUrl: LOGIN_PAGES.tiktok || null,
        slug: platformSlug('TikTok'),
        hasFollowerCollector: typeof followerCollectors.tiktok === 'function',
      }));
    `), 0, 'sidecar TikTok contract');
    const parsed = JSON.parse(sidecarRes.stdout.trim());
    assert.equal(parsed.hasAll, true, 'ALL_PLATFORMS missing tiktok');
    assert.equal(parsed.cn, 'TikTok', 'SLUG_TO_CN.tiktok must be TikTok');
    assert.match(parsed.loginUrl || '', /^https:\/\//, 'LOGIN_PAGES.tiktok must be https URL');
    assert.equal(parsed.slug, 'tiktok', 'platformSlug("TikTok") must return "tiktok"');
    assert.equal(parsed.hasFollowerCollector, true, 'followerCollectors.tiktok must be a function');

    return 'all post-M4 structural contracts verified';
  }));

  return results;
}
