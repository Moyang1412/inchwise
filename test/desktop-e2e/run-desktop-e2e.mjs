#!/usr/bin/env node
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import * as assertions from './lib/assertions.mjs';
import { createAppDriver } from './lib/app-driver.mjs';
import * as canonical from './lib/canonical-ref.mjs';
import * as guards from './lib/guards.mjs';
import { createSandbox } from './lib/sandbox.mjs';
import * as visual from './lib/visual.mjs';
import { startMockCluster } from './mocks/mock-cluster.mjs';
import {
  ALL_FEATURES,
  filterCases,
  loadAllCases,
  summarizeCaseCounts,
  validateCoverageThresholds,
} from './tiers/index.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const FIXTURES_DIR = path.join(__dirname, 'fixtures');
const REAL_HOME = process.env.HOME || os.homedir();

function assertNodeVersion() {
  const [major, minor] = process.versions.node.split('.').map(Number);
  if (major < 22 || (major === 22 && minor < 5)) {
    throw new Error(`Node.js >=22.5 required, found ${process.versions.node}`);
  }
}

function printHelp() {
  process.stdout.write(`Inchwise 1.0 Desktop Opaque-Box E2E Runner

Usage:
  node test/desktop-e2e/run-desktop-e2e.mjs [options]

Options:
  --mode <selfcheck|app>  Execution mode (default: selfcheck)
  --tier <1|2|3|4|5|all>  Tier selection (default: all; all runs Tiers 1-4 = 214)
  --include-tier5         Include Tier 5 white-box adversarial cases with --tier all
  --feature <FI-XX>       Filter cases by feature ID (e.g. FI-04)
  --app-bin <path>        Path to built desktop binary (for --mode app)
  --ui-url <url>          Running frontend/Vite URL (for --mode app)
  --report <path>         Write structured JSON report to file
  --json                  Emit structured JSON report to stdout
  --strict-counts         Enforce Tier 1-4 minimum threshold counts regardless of filters
  --verbose               Print detailed per-case output
  --help, -h              Show this help message and exit 0

Exit Codes:
  0    All checks passed, guards passed, cleanup verified (and thresholds met if checked)
  1    Check failure, guard failure, cleanup failure, or threshold violation
  2    Invalid CLI arguments
  130  Aborted on SIGINT (after cleanup)
  143  Aborted on SIGTERM (after cleanup)
`);
}

function parseArgs(argv) {
  const opts = {
    mode: 'selfcheck',
    tier: 'all',
    includeTier5: false,
    feature: null,
    appBin: null,
    uiUrl: null,
    report: null,
    json: false,
    strictCounts: false,
    verbose: false,
    help: false,
  };

  const readVal = (idx, flag) => {
    const val = argv[idx + 1];
    if (!val || val.startsWith('-')) {
      return { error: `${flag} requires a value` };
    }
    return { val };
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--help' || arg === '-h') {
      opts.help = true;
    } else if (arg === '--json') {
      opts.json = true;
    } else if (arg === '--strict-counts') {
      opts.strictCounts = true;
    } else if (arg === '--include-tier5') {
      opts.includeTier5 = true;
    } else if (arg === '--verbose') {
      opts.verbose = true;
    } else if (arg === '--mode') {
      const r = readVal(i, '--mode');
      if (r.error) return r;
      if (r.val !== 'selfcheck' && r.val !== 'app') {
        return { error: `Invalid --mode "${r.val}" (expected selfcheck | app)` };
      }
      opts.mode = r.val;
      i += 1;
    } else if (arg === '--tier') {
      const r = readVal(i, '--tier');
      if (r.error) return r;
      if (!['1', '2', '3', '4', '5', 'all'].includes(r.val)) {
        return { error: `Invalid --tier "${r.val}" (expected 1 | 2 | 3 | 4 | 5 | all)` };
      }
      opts.tier = r.val;
      i += 1;
    } else if (arg === '--feature') {
      const r = readVal(i, '--feature');
      if (r.error) return r;
      if (!ALL_FEATURES.includes(r.val)) {
        return { error: `Invalid --feature "${r.val}" (expected FI-01..FI-17)` };
      }
      opts.feature = r.val;
      i += 1;
    } else if (arg === '--app-bin') {
      const r = readVal(i, '--app-bin');
      if (r.error) return r;
      opts.appBin = r.val;
      i += 1;
    } else if (arg === '--ui-url') {
      const r = readVal(i, '--ui-url');
      if (r.error) return r;
      opts.uiUrl = r.val;
      i += 1;
    } else if (arg === '--report') {
      const r = readVal(i, '--report');
      if (r.error) return r;
      opts.report = r.val;
      i += 1;
    } else {
      return { error: `Unknown argument: ${arg}` };
    }
  }
  return { opts };
}

function formatHumanReport(report, { verbose = false } = {}) {
  const lines = [];
  lines.push(`=== Inchwise Desktop E2E Report (mode=${report.mode}, tier=${report.tier}${report.feature ? `, feature=${report.feature}` : ''}) ===`);
  for (const r of report.results) {
    lines.push(`[${r.status}] [T${r.tier}] ${r.id} (${r.feature}) — ${r.title} (${r.durationMs}ms)`);
    if (r.status === 'FAIL' && r.error) {
      lines.push(`       ERROR: ${r.error}`);
    } else if (verbose && r.detail) {
      lines.push(`       ${r.detail}`);
    }
  }
  lines.push('--- Summary ---');
  lines.push(`Total: ${report.summary.total} | PASS: ${report.summary.passed} | FAIL: ${report.summary.failed} | SKIP: ${report.summary.skipped}`);
  lines.push(`Discovered cases: T1=${report.coverage.discovered.byTier[1]} T2=${report.coverage.discovered.byTier[2]} T3=${report.coverage.discovered.byTier[3]} T4=${report.coverage.discovered.byTier[4]}${report.coverage.discovered.byTier[5] ? ` T5=${report.coverage.discovered.byTier[5]}` : ''} (total=${report.coverage.discovered.total})`);
  if (verbose) {
    const activeFeatures = Object.entries(report.coverage.discovered.byFeature)
      .filter(([, counts]) => counts.total > 0)
      .map(([f, counts]) => `${f}(T1=${counts[1]},T2=${counts[2]},T3=${counts[3]},T4=${counts[4]})`);
    lines.push(`Features populated: ${activeFeatures.join(', ') || 'none'}`);
  }
  if (report.coverage.checked) {
    lines.push(`Coverage thresholds: ${report.coverage.ok ? 'PASS' : 'FAIL'}`);
    if (!report.coverage.ok) {
      for (const v of report.coverage.violations) {
        lines.push(`  - ${v}`);
      }
    }
  } else {
    lines.push('Coverage thresholds: NOT_CHECKED (filtered run without --strict-counts)');
  }
  lines.push(`Real user state SHA-256 unchanged: ${report.safety.realStateUnchanged ? 'PASS' : 'FAIL'}`);
  if (!report.safety.realStateUnchanged) {
    lines.push(`  Real state diffs: ${report.safety.realStateDiffs.join('; ')}`);
  }
  lines.push(`Secret-leak scan (${report.safety.secretScan.filesScanned} files): ${report.safety.secretScan.ok ? 'PASS' : 'FAIL'}`);
  if (!report.safety.secretScan.ok) {
    lines.push(`  Findings: ${JSON.stringify(report.safety.secretScan.findings)}`);
  }
  lines.push(`Temp sandbox cleanup verified: ${report.safety.cleanupVerified ? 'PASS' : 'FAIL'}`);
  lines.push(`Result: ${report.ok ? 'PASS' : 'FAIL'}`);
  return `${lines.join('\n')}\n`;
}

async function runSingleCase(tc, ctx) {
  const start = Date.now();
  try {
    const detail = await tc.run(ctx);
    return {
      id: tc.id,
      feature: tc.feature,
      tier: tc.tier,
      title: tc.title,
      sourceFile: tc.sourceFile,
      status: 'PASS',
      durationMs: Date.now() - start,
      detail: typeof detail === 'string' ? detail : (detail ? JSON.stringify(detail) : 'ok'),
    };
  } catch (err) {
    if (err?.name === 'AbortError') throw err;
    return {
      id: tc.id,
      feature: tc.feature,
      tier: tc.tier,
      title: tc.title,
      sourceFile: tc.sourceFile,
      status: 'FAIL',
      durationMs: Date.now() - start,
      error: err instanceof Error ? err.message : String(err),
    };
  }
}

async function main() {
  const { opts, error } = parseArgs(process.argv.slice(2));
  if (error) {
    process.stderr.write(`Error: ${error}\n`);
    process.exit(2);
  }
  if (opts.help) {
    printHelp();
    process.exit(0);
  }

  assertNodeVersion();

  const realStateBefore = guards.captureRealStateSet(REAL_HOME);
  const sandbox = createSandbox({ realHome: REAL_HOME });
  let mockCluster = null;
  let abortedSignal = null;
  let abortPromise = null;

  const onSignal = (signal) => {
    const exitCode = signal === 'SIGINT' ? 130 : 143;
    if (abortedSignal) {
      sandbox.forceKillChildrenSync();
      try { sandbox.cleanup(); } catch { /* best effort */ }
      process.stderr.write(`Force aborted on ${signal}\n`);
      process.exit(exitCode);
    }
    abortedSignal = signal;
    abortPromise = (async () => {
      await sandbox.abortAndWaitChildren(signal);
      if (mockCluster) {
        try { await mockCluster.close(); } catch { /* ignore */ }
      }
      try { sandbox.cleanup(); } catch { /* best effort */ }
      process.stderr.write(`Aborted on ${signal}; cleaned up sandbox\n`);
      process.exit(exitCode);
    })();
  };

  process.on('SIGINT', onSignal);
  process.on('SIGTERM', onSignal);

  const startedAt = new Date().toISOString();
  const startMs = Date.now();
  const results = [];
  let runError = null;
  let discoveredCounts = { total: 0, byTier: { 1: 0, 2: 0, 3: 0, 4: 0 }, byFeature: {} };
  let thresholdCheck = { checked: false, ok: true, violations: [] };

  try {
    const loadTier5 = opts.tier === '5' || opts.includeTier5;
    const allCases = await loadAllCases({ includeTier5: loadTier5 });
    discoveredCounts = summarizeCaseCounts(allCases);
    const selectedCases = filterCases(allCases, { tier: opts.tier, feature: opts.feature });

    const shouldCheckThresholds = (opts.tier === 'all' && !opts.feature) || opts.strictCounts;
    if (shouldCheckThresholds) {
      const check = validateCoverageThresholds(discoveredCounts, { feature: opts.feature });
      thresholdCheck = { checked: true, ok: check.ok, violations: check.violations };
    }

    if (selectedCases.length === 0 && !opts.strictCounts) {
      throw new Error(`No test cases matched filter (tier=${opts.tier}, feature=${opts.feature || 'any'})`);
    }

    mockCluster = await startMockCluster();
    const appDriver = createAppDriver({
      mode: opts.mode,
      sandbox,
      mocks: mockCluster,
      appBin: opts.appBin,
      uiUrl: opts.uiUrl,
    });

    const ctx = {
      mode: opts.mode,
      sandbox,
      sandboxRoot: sandbox.root,
      fixturesDir: FIXTURES_DIR,
      mocks: mockCluster,
      appDriver,
      assert: {
        ...assertions,
        stateV2Envelope: assertions.assertStateV2Envelope,
        canonicalParity: assertions.assertCanonicalParity,
        noSensitiveLeak: assertions.assertNoSensitiveLeak,
        throwsAsync: assertions.assertThrowsAsync,
        httpStatus: assertions.assertHttpStatus,
        noPathTraversal: assertions.assertNoPathTraversal,
      },
      guards,
      canonical,
      visual,
    };

    for (const tc of selectedCases) {
      if (sandbox.abortSignal.aborted) break;
      mockCluster.resetAll();
      const res = await runSingleCase(tc, ctx);
      results.push(res);
    }
  } catch (err) {
    if (!abortedSignal && err?.name !== 'AbortError') {
      runError = err instanceof Error ? err.message : String(err);
    }
  } finally {
    if (!abortedSignal) {
      process.removeListener('SIGINT', onSignal);
      process.removeListener('SIGTERM', onSignal);
    }
    if (mockCluster) {
      try {
        await mockCluster.close();
      } catch (closeErr) {
        if (!runError) runError = closeErr instanceof Error ? closeErr.message : String(closeErr);
      }
    }
  }

  if (abortedSignal && abortPromise) {
    await abortPromise;
    return;
  }

  let cleanupVerified = false;
  try {
    cleanupVerified = sandbox.cleanup() && !fs.existsSync(sandbox.sandboxDir);
  } catch (cleanErr) {
    cleanupVerified = false;
    if (!runError) runError = cleanErr instanceof Error ? cleanErr.message : String(cleanErr);
  }

  const realStateAfter = guards.captureRealStateSet(REAL_HOME);
  const stateCmp = guards.compareStateFingerprints(realStateBefore, realStateAfter);
  const secretScan = guards.scanDirectoryForSecrets(__dirname);

  const passed = results.filter((r) => r.status === 'PASS').length;
  const failed = results.filter((r) => r.status === 'FAIL').length;
  const skipped = results.filter((r) => r.status === 'SKIP').length;

  const ok = !runError
    && failed === 0
    && (!thresholdCheck.checked || thresholdCheck.ok)
    && cleanupVerified
    && stateCmp.ok
    && secretScan.ok;

  const report = {
    ok,
    mode: opts.mode,
    tier: opts.tier,
    feature: opts.feature,
    startedAt,
    finishedAt: new Date().toISOString(),
    durationMs: Date.now() - startMs,
    runError,
    summary: {
      total: results.length,
      passed,
      failed,
      skipped,
    },
    coverage: {
      discovered: discoveredCounts,
      ...thresholdCheck,
    },
    safety: {
      realStateUnchanged: stateCmp.ok,
      realStateDiffs: stateCmp.diffs,
      secretScan,
      cleanupVerified,
      sandboxDirBasename: path.basename(sandbox.sandboxDir),
    },
    results,
  };

  if (opts.report) {
    const reportPath = path.resolve(opts.report);
    fs.mkdirSync(path.dirname(reportPath), { recursive: true });
    fs.writeFileSync(reportPath, `${JSON.stringify(report, null, 2)}\n`, 'utf8');
  }

  if (opts.json) {
    process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
  } else {
    process.stdout.write(formatHumanReport(report, { verbose: opts.verbose }));
    if (runError) process.stderr.write(`Fatal error: ${runError}\n`);
  }

  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  process.stderr.write(`Fatal desktop-e2e runner error: ${err instanceof Error ? err.stack || err.message : String(err)}\n`);
  process.exit(1);
});
