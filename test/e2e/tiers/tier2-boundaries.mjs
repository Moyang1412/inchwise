import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import {
  DIST_BIN_PATH,
  E2E_DIR,
  PROJECT_ROOT,
  assertCmdExit,
  runCheck,
  runCmd,
  snapshotDirListing,
  verifyTamperDetectorSelfCheck,
} from '../lib/harness.mjs';
import {
  createSidecarSandbox,
  occupyEphemeralPort,
  runSidecarHub,
  runSidecarNodeEval,
} from '../lib/sidecar-sandbox.mjs';

export async function runTier2(ctx) {
  const results = [];

  results.push(await runCheck(ctx, {
    id: 'T2-cli-negative-flag-exit-2',
    tier: 2,
    feature: 'F16',
    title: 'Runner CLI rejects unknown/malformed flags with exit code 2',
  }, async () => {
    const runner = path.join(E2E_DIR, 'run-e2e.mjs');
    for (const args of [['--bogus-flag'], ['--mode', 'invalid'], ['--tier', '99'], ['--mode']]) {
      const res = assertCmdExit(await runCmd(process.execPath, [runner, ...args], { env: ctx.childEnv }), 2, `run-e2e ${args.join(' ')}`);
      assert.ok(res.stderr.length > 0, `Expected error message on stderr for ${args.join(' ')}`);
    }
    return 'all invalid runner CLI flags exited 2';
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-tamper-detector-self-check',
    tier: 2,
    feature: 'R6,F16',
    title: 'Real-state SHA-256 tamper detector catches simulated hash mismatch on temp sentinel',
  }, () => {
    const info = verifyTamperDetectorSelfCheck(ctx.runRoot);
    return `tamper caught: ${info.beforeHash.slice(0, 12)} -> ${info.afterHash.slice(0, 12)}`;
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-quota-budget-boundaries',
    tier: 2,
    feature: 'F7,F12',
    title: ctx.mode === 'full'
      ? 'Budget root boundary checks (clean/existing/CutLoomBudget/symlink) & native --self-test-integrations quota ceiling'
      : 'Sidecar resolveBudgetRoot boundary checks (clean/existing/CutLoomBudget/symlinked Inchwise guard)',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx);
    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const budgetRes = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import assert from 'node:assert/strict';
      import fs from 'node:fs';
      import path from 'node:path';
      import { resolveBudgetRoot } from ${JSON.stringify(cfgUrl)};

      const base = fs.mkdtempSync(path.join(${JSON.stringify(sandbox.dir)}, 'budget-cases-'));

      // 1. Clean support dir -> <support>/Inchwise/budget
      const cleanSupport = path.join(base, 'clean');
      fs.mkdirSync(cleanSupport, { recursive: true });
      assert.equal(resolveBudgetRoot(cleanSupport), path.join(cleanSupport, 'Inchwise', 'budget'));

      // 2. Existing Inchwise/budget dir -> <support>/Inchwise/budget
      const existingSupport = path.join(base, 'existing');
      fs.mkdirSync(path.join(existingSupport, 'Inchwise', 'budget'), { recursive: true });
      assert.equal(resolveBudgetRoot(existingSupport), path.join(existingSupport, 'Inchwise', 'budget'));

      // 3. Legacy CutLoomBudget fallback when Inchwise/budget absent
      const legacySupport = path.join(base, 'legacy');
      fs.mkdirSync(path.join(legacySupport, 'CutLoomBudget'), { recursive: true });
      assert.equal(resolveBudgetRoot(legacySupport), path.join(legacySupport, 'CutLoomBudget'));

      // 4. Symlinked Inchwise -> outsideInchwise guard returns CutLoomBudget (never escapes Application Support)
      const symlinkSupport = path.join(base, 'symlinked');
      const outsideTarget = path.join(base, 'outside-target');
      fs.mkdirSync(symlinkSupport, { recursive: true });
      fs.mkdirSync(outsideTarget, { recursive: true });
      fs.symlinkSync(outsideTarget, path.join(symlinkSupport, 'Inchwise'));
      assert.equal(resolveBudgetRoot(symlinkSupport), path.join(symlinkSupport, 'CutLoomBudget'));

      console.log('resolveBudgetRoot: 4 boundary cases passed');
    `), 0, 'resolveBudgetRoot boundaries');
    assert.match(budgetRes.stdout, /resolveBudgetRoot: 4 boundary cases passed/);

    if (ctx.mode === 'full') {
      const intRes = assertCmdExit(
        await runCmd(DIST_BIN_PATH, ['--self-test-integrations'], { env: ctx.childEnv, timeoutMs: 180000 }),
        0,
        'T2 --self-test-integrations quota ceiling'
      );
      assert.match(intRes.stdout, /Integration self-test passed:/);
      return `resolveBudgetRoot(4) + ${intRes.stdout.trim().split('\n').at(-1)}`;
    }
    return 'resolveBudgetRoot(4) passed (native quota ceiling deferred to --mode full)';
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-sidecar-missing-inchwise-bin',
    tier: 2,
    feature: 'F4',
    title: 'Sidecar doctor handles missing INCHWISE_BIN cleanly (accountsUnknown, zero Chrome launch)',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx, { missingInchwiseBin: true });
    const res = assertCmdExit(await runSidecarHub(sandbox, ['doctor']), 0, 'hub.mjs doctor missing bin');
    assert.match(res.stdout, /没读到积微的账号列表，这次没有检查登录/);
    return 'accountsUnknown graceful exit';
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-sidecar-weak-widget-token-rejected',
    tier: 2,
    feature: 'F4,F15',
    title: 'Widget server rejects empty, short (<24 chars), and placeholder widgetToken values',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx);
    const wsUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'widget-server.mjs')).href;
    const res = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import assert from 'node:assert/strict';
      import { startWidgetServer } from ${JSON.stringify(wsUrl)};
      for (const badToken of ['', 'short', '23-chars-just-too-short', 'REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN']) {
        await assert.rejects(
          startWidgetServer({
            config: { web: { host: '127.0.0.1', port: 0, widgetToken: badToken } },
            getSummary: () => ({ totalFollowers: 0, brands: [] }),
            thumbCacheDir: ${JSON.stringify(sandbox.thumbCacheDir)},
          }),
          /至少 24 位/,
          'Expected weak token rejection for ' + JSON.stringify(badToken)
        );
      }
      console.log('4 weak/placeholder tokens rejected');
    `), 0, 'weak widget token rejection');
    assert.match(res.stdout, /4 weak\/placeholder tokens rejected/);
    return '4 weak/placeholder tokens rejected';
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-sidecar-corrupt-config-and-traversal',
    tier: 2,
    feature: 'F9,F15',
    title: 'Corrupt JSON SIDECAR_CONFIG fails cleanly & comment safeName/commentFilePath block path traversal',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx);
    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const commentsUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'comments.mjs')).href;
    fs.writeFileSync(sandbox.configPath, '{broken json!!!', 'utf8');
    const cfgRes = await runSidecarNodeEval(sandbox, `
      import { loadConfig } from ${JSON.stringify(cfgUrl)};
      try { loadConfig(); process.exit(1); } catch (e) { console.log(e.name + ':' + e.message); }
    `);
    assertCmdExit(cfgRes, 0, 'corrupt SIDECAR_CONFIG handling');
    assert.match(cfgRes.stdout, /SyntaxError:/);

    const traversalRes = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import path from 'node:path';
      import assert from 'node:assert/strict';
      import { safeName, commentFilePath } from ${JSON.stringify(commentsUrl)};
      for (const bad of ['..', '.', '../etc/passwd', '../../root', '']) {
        const safe = safeName(bad);
        assert.ok(!/^\\.+$/.test(safe), 'safeName returned dots: ' + safe);
        assert.ok(!safe.includes('/') && !safe.includes('\\\\'), 'safeName contains slash: ' + safe);
      }
      const root = ${JSON.stringify(sandbox.workspaceDir)};
      const resolved = commentFilePath(root, '..', '../evil');
      assert.ok(resolved.startsWith(path.resolve(root, 'comments') + path.sep), 'escaped comments dir: ' + resolved);
      console.log(resolved);
    `), 0, 'safeName & commentFilePath traversal guard');
    return `traversal blocked -> ${path.basename(traversalRes.stdout.trim())}`;
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-sidecar-port-conflict',
    tier: 2,
    feature: 'F4',
    title: 'Sidecar rejects occupied port 9335 (EADDRINUSE) and auto-allocates non-conflicting 9335+ brand profiles with 0600 perms',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx);
    let blocker = null;
    let occupiedPort = 9335;
    let hostAlreadyBound9335 = false;
    try {
      blocker = await occupyEphemeralPort('127.0.0.1', 9335);
    } catch (err) {
      if (err && err.code === 'EADDRINUSE') {
        hostAlreadyBound9335 = true;
        blocker = await occupyEphemeralPort('127.0.0.1', 0);
        occupiedPort = blocker.port;
      } else {
        throw err;
      }
    }

    const cfgUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'config.mjs')).href;
    const wsUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'widget-server.mjs')).href;
    try {
      const startPort = hostAlreadyBound9335 ? occupiedPort : 9335;
      const res = assertCmdExit(await runSidecarNodeEval(sandbox, `
        import assert from 'node:assert/strict';
        import fs from 'node:fs';
        import { allocateFreePort, brandProfileKey, ensureBrandProfile } from ${JSON.stringify(cfgUrl)};
        import { startWidgetServer } from ${JSON.stringify(wsUrl)};

        await assert.rejects(
          startWidgetServer({
            config: { web: { host: '127.0.0.1', port: ${occupiedPort}, widgetToken: ${JSON.stringify(sandbox.widgetToken)} } },
            getSummary: () => ({ totalFollowers: 0, brands: [] }),
            thumbCacheDir: ${JSON.stringify(sandbox.thumbCacheDir)},
          }),
          (err) => err && err.code === 'EADDRINUSE'
        );

        const nextPort = await allocateFreePort(new Set(), ${startPort});
        assert.ok(
          nextPort >= 9335 && nextPort !== 9333 && nextPort !== 9334 && nextPort !== ${occupiedPort},
          'Expected free port >=9335 avoiding 9333/9334/occupied, got ' + nextPort
        );

        const p1 = await ensureBrandProfile('T2 Brand Port Test', {
          configPath: ${JSON.stringify(sandbox.configPath)},
          supportRoot: ${JSON.stringify(sandbox.supportDir)},
          startPort: ${startPort},
        });
        assert.equal(p1.created, true);
        assert.match(p1.profile.key, /^[a-z0-9-]{1,40}$/);
        assert.equal(p1.profile.key, 't2-brand-port-test');
        assert.ok(
          p1.profile.chromePort >= 9335 && p1.profile.chromePort !== 9333 && p1.profile.chromePort !== 9334 && p1.profile.chromePort !== ${occupiedPort},
          'Unexpected chromePort for p1: ' + p1.profile.chromePort
        );
        assert.ok(p1.profile.userDataDir.startsWith(${JSON.stringify(sandbox.supportDir)}));

        const p2 = await ensureBrandProfile('中文端口品牌测试', {
          configPath: ${JSON.stringify(sandbox.configPath)},
          supportRoot: ${JSON.stringify(sandbox.supportDir)},
          startPort: ${startPort},
        });
        assert.equal(p2.created, true);
        assert.match(p2.profile.key, /^brand-[0-9a-f]{8}$/);
        assert.match(p2.profile.key, /^[a-z0-9-]{1,40}$/);
        assert.ok(
          p2.profile.chromePort >= 9335 && p2.profile.chromePort !== 9333 && p2.profile.chromePort !== 9334 && p2.profile.chromePort !== ${occupiedPort} && p2.profile.chromePort !== p1.profile.chromePort,
          'Unexpected chromePort for p2: ' + p2.profile.chromePort
        );

        const mode = fs.statSync(${JSON.stringify(sandbox.configPath)}).mode & 0o777;
        assert.equal(mode, 0o600, 'Expected config.json mode 0o600, got 0o' + mode.toString(8));

        assert.equal(brandProfileKey('T2 Brand Port Test', new Set(['t2-brand-port-test'])), 't2-brand-port-test-2');
        console.log(JSON.stringify({
          occupiedPort: ${occupiedPort},
          hostAlreadyBound9335: ${hostAlreadyBound9335},
          p1Key: p1.profile.key,
          p1Port: p1.profile.chromePort,
          p2Key: p2.profile.key,
          p2Port: p2.profile.chromePort,
        }));
      `), 0, 'T2 port conflict & profile allocation');
      const info = JSON.parse(res.stdout.trim());
      return `occupied=${info.occupiedPort} (host9335=${info.hostAlreadyBound9335}), allocated=${info.p1Key}:${info.p1Port},${info.p2Key}:${info.p2Port}`;
    } finally {
      await blocker.close();
    }
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-widget-server-negative-http',
    tier: 2,
    feature: 'F4,F9',
    title: 'Widget HTTP server enforces 401 bad/missing token, 405 write methods, 410 /api/widget/code, 404 unknown',
  }, async () => {
    const sandbox = createSidecarSandbox(ctx);
    const wsUrl = pathToFileURL(path.join(PROJECT_ROOT, 'sidecar', 'src', 'widget-server.mjs')).href;
    const res = assertCmdExit(await runSidecarNodeEval(sandbox, `
      import assert from 'node:assert/strict';
      import { startWidgetServer } from ${JSON.stringify(wsUrl)};
      const srv = await startWidgetServer({
        config: { web: { host: '127.0.0.1', port: 0, widgetToken: ${JSON.stringify(sandbox.widgetToken)} } },
        getSummary: () => ({ activeOnly: true, totalFollowers: 100, brands: [] }),
        thumbCacheDir: ${JSON.stringify(sandbox.thumbCacheDir)},
      });
      try {
        const rMissing = await fetch(srv.url + '/api/widget');
        assert.equal(rMissing.status, 401);

        const rWrong = await fetch(srv.url + '/api/widget?t=wrong-token-value');
        assert.equal(rWrong.status, 401);

        const rPost = await fetch(srv.url + '/api/widget?t=' + ${JSON.stringify(sandbox.widgetToken)}, { method: 'POST', body: '{}' });
        assert.equal(rPost.status, 405);

        const rPut = await fetch(srv.url + '/api/widget?t=' + ${JSON.stringify(sandbox.widgetToken)}, { method: 'PUT', body: '{}' });
        assert.equal(rPut.status, 405);

        const rGone = await fetch(srv.url + '/api/widget/code?t=' + ${JSON.stringify(sandbox.widgetToken)});
        assert.equal(rGone.status, 410);

        const rNotFound = await fetch(srv.url + '/api/unknown?t=' + ${JSON.stringify(sandbox.widgetToken)});
        assert.equal(rNotFound.status, 404);

        console.log('HTTP 401/405/410/404 verified');
      } finally {
        srv.server.closeAllConnections?.();
        await new Promise((resolve) => srv.server.close(resolve));
      }
    `), 0, 'widget-server negative HTTP');
    assert.match(res.stdout, /HTTP 401\/405\/410\/404 verified/);
    return 'HTTP 401/405/410/404 verified';
  }));

  // --- Full-mode checks (native CLI isolation guards, validation, recovery) ---

  results.push(await runCheck(ctx, {
    id: 'T2-native-isolation-guards',
    tier: 2,
    feature: 'R6,F16',
    title: 'Native --verify-ui & --dump-snapshots reject omitted, real, lowercase, dangling & live symlinked Inchwise roots without writes',
    requiresFull: true,
  }, async () => {
    const beforeListing = snapshotDirListing(ctx.appSupportDir);
    const shotTmp = ctx.makeTempDir('guard-shots');
    const realRootCandidate = path.join(ctx.appSupportDir, 'Inchwise');
    const lowerRootCandidate = path.join(ctx.appSupportDir, 'inchwise');
    const linkDir = ctx.makeTempDir('guard-symlink');
    const danglingSymlink = path.join(linkDir, 'dangling-alias-to-inchwise');
    fs.symlinkSync(realRootCandidate, danglingSymlink);

    const rejectedNonLive = [
      ['--verify-ui'],
      ['--dump-snapshots', shotTmp],
      ['--verify-ui', '--root', realRootCandidate],
      ['--dump-snapshots', shotTmp, '--root', lowerRootCandidate],
      ['--verify-ui', '--root', danglingSymlink],
    ];
    for (const args of rejectedNonLive) {
      const res = await runCmd(DIST_BIN_PATH, args, { env: ctx.childEnv, timeoutMs: 30000 });
      assert.equal(res.error, null, `Invocation error for ${args.join(' ')}: ${res.error?.message}`);
      assert.ok(res.status !== null && res.status !== 0, `Expected non-null non-zero exit for ${args.join(' ')}, got status=${res.status}, signal=${res.signal}`);
    }
    const afterNonLiveListing = snapshotDirListing(ctx.appSupportDir);
    assert.deepEqual(afterNonLiveListing, beforeListing, 'Rejected CLI invocations wrote to isolated Application Support');

    // Now test live-directory symlink pointing to an existing Inchwise directory
    fs.mkdirSync(realRootCandidate, { recursive: true });
    const beforeLiveListing = snapshotDirListing(ctx.appSupportDir);
    const liveSymlink = path.join(linkDir, 'live-alias-to-inchwise');
    fs.symlinkSync(realRootCandidate, liveSymlink);
    const rejectedLive = [
      ['--verify-ui', '--root', liveSymlink],
      ['--dump-snapshots', shotTmp, '--root', liveSymlink],
    ];
    for (const args of rejectedLive) {
      const res = await runCmd(DIST_BIN_PATH, args, { env: ctx.childEnv, timeoutMs: 30000 });
      assert.equal(res.error, null, `Invocation error for live symlink ${args.join(' ')}: ${res.error?.message}`);
      assert.ok(res.status !== null && res.status !== 0, `Expected non-null non-zero exit for live symlink ${args.join(' ')}, got status=${res.status}, signal=${res.signal}`);
    }
    const afterLiveListing = snapshotDirListing(ctx.appSupportDir);
    assert.deepEqual(afterLiveListing, beforeLiveListing, 'Live symlink CLI invocations wrote inside isolated Application Support/Inchwise');

    return `${rejectedNonLive.length + rejectedLive.length} unsafe roots (incl. dangling & live symlinks) rejected with zero writes`;
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-native-malformed-root-and-removed-flags',
    tier: 2,
    feature: 'F15,F16',
    title: 'Native CLI rejects malformed --root and removed 3.0 flags with exit code 2',
    requiresFull: true,
  }, async () => {
    const ws = ctx.makeWorkspaceDir('neg-flags');
    const cases = [
      ['--root', '--export', 'accounts'],
      ['--export', 'agent', '--root', ws],
      ['--export', '--root', ws],
      ['--create-item', '--title', 'x', '--root', ws],
      ['--import-asset', '--file', 'x', '--root', ws],
    ];
    for (const args of cases) {
      assertCmdExit(await runCmd(DIST_BIN_PATH, args, { env: ctx.childEnv, timeoutMs: 25000 }), 2, `Inchwise ${args.join(' ')}`);
    }
    return `${cases.length} malformed/removed commands exited 2`;
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-account-cli-browser-key-validation',
    tier: 2,
    feature: 'F4',
    title: 'AccountAgentCLI rejects invalid browser:Bad_Key (exit 1) and accepts valid browser:<slug> (exit 0)',
    requiresFull: true,
  }, async () => {
    const ws = ctx.makeWorkspaceDir('browser-key');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', ws], { env: ctx.childEnv }), 0, 'seed-extended');

    const bad = assertCmdExit(
      await runCmd(DIST_BIN_PATH, [
        'account', 'snapshot', 'add',
        '--account', 'acct_modian_bilibili',
        '--date', '2026-11-20',
        '--followers', '1200',
        '--source', 'browser:Bad_Key',
        '--root', ws,
      ], { env: ctx.childEnv }),
      1,
      'invalid browser:Bad_Key'
    );
    const badJson = JSON.parse(bad.stdout);
    assert.equal(badJson.ok, false);

    const good = assertCmdExit(
      await runCmd(DIST_BIN_PATH, [
        'account', 'snapshot', 'add',
        '--account', 'acct_modian_bilibili',
        '--date', '2026-11-20',
        '--followers', '1200',
        '--source', 'browser:e2e-valid-key-99',
        '--root', ws,
      ], { env: ctx.childEnv }),
      0,
      'valid browser:e2e-valid-key-99'
    );
    const goodJson = JSON.parse(good.stdout);
    assert.equal(goodJson.ok, true);
    assert.equal(goodJson.status, 'active');
    return 'browser key regex boundary enforced';
  }));

  results.push(await runCheck(ctx, {
    id: 'T2-corrupt-and-pending-commit-recovery',
    tier: 2,
    feature: 'F10,F15',
    title: 'WorkspaceStore recovers corrupt state.json from backup and replays pending-commit.json idempotently',
    requiresFull: true,
  }, async () => {
    // 1. Corrupt state.json backup recovery
    const corruptWs = ctx.makeWorkspaceDir('corrupt-ws');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', corruptWs], { env: ctx.childEnv }), 0, 'seed corrupt ws');
    fs.mkdirSync(path.join(corruptWs, 'backups'), { recursive: true });
    fs.copyFileSync(path.join(corruptWs, 'state.json'), path.join(corruptWs, 'backups', 'state-good.json'));
    fs.writeFileSync(path.join(corruptWs, 'state.json'), '{broken', 'utf8');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', corruptWs], { env: ctx.childEnv }), 0, 'recover corrupt ws');
    const corruptEntries = fs.readdirSync(corruptWs).filter((f) => f.startsWith('corrupt-'));
    assert.ok(corruptEntries.length >= 1, 'Expected corrupt-* backup artifact');
    const restored = JSON.parse(fs.readFileSync(path.join(corruptWs, 'state.json'), 'utf8'));
    assert.ok(Array.isArray(restored.accounts) && restored.accounts.length > 0, 'Expected restored accounts array');

    // 2. Pending commit idempotent crash recovery
    const pendingWs = ctx.makeWorkspaceDir('pending-ws');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', pendingWs], { env: ctx.childEnv }), 0, 'seed pending ws');
    const state = JSON.parse(fs.readFileSync(path.join(pendingWs, 'state.json'), 'utf8'));
    const meta = state.coreMeta;
    const pending = {
      afterHash: meta.stateHash,
      event: { id: 'evt:e2e-crash-test', revision: meta.revision, action: 'e2e_crash_recovery_test' },
      receipt: {
        id: 'rcpt:e2e-crash-test',
        kind: 'receipt',
        status: 'accepted',
        revision: meta.revision,
        afterHash: meta.stateHash,
        idempotencyKey: 'e2e-crash-idem-1',
      },
    };
    fs.writeFileSync(path.join(pendingWs, 'pending-commit.json'), JSON.stringify(pending), 'utf8');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', pendingWs], { env: ctx.childEnv }), 0, 'pending recovery #1');
    assertCmdExit(await runCmd(DIST_BIN_PATH, ['--seed-extended-accounts', '--root', pendingWs], { env: ctx.childEnv }), 0, 'pending recovery #2');
    assert.equal(fs.existsSync(path.join(pendingWs, 'pending-commit.json')), false, 'pending-commit.json must be removed');
    const events = fs.readFileSync(path.join(pendingWs, 'events.ndjson'), 'utf8')
      .split('\n')
      .filter(Boolean)
      .map((line) => JSON.parse(line));
    const matches = events.filter((e) => e.id === 'evt:e2e-crash-test');
    assert.equal(matches.length, 1, `Expected 1 recovered event, got ${matches.length}`);

    return 'corrupt backup & pending-commit recovery verified';
  }));

  return results;
}
