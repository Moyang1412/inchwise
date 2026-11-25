#!/usr/bin/env node
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  captureRealStateSet,
  compareStateFingerprints,
  createIsolatedRunContext,
} from './lib/harness.mjs';
import { runTier1 } from './tiers/tier1-features.mjs';
import { runTier2 } from './tiers/tier2-boundaries.mjs';
import { runTier3 } from './tiers/tier3-combinations.mjs';
import { runTier4 } from './tiers/tier4-scenarios.mjs';

const REAL_HOME = process.env.HOME || os.homedir();

function printHelp() {
  process.stdout.write(`Inchwise Opaque-Box E2E Verification Suite

Usage:
  node test/e2e/run-e2e.mjs [options]

Options:
  --mode <static|full>   Execution mode (default: static)
                         - static: safe during parallel development; skips built-app checks
                         - full: runs complete suite against dist-next/Inchwise.app (0 skips allowed)
  --tier <1|2|3|4|all>   Tier selection (default: all)
  --json                 Emit structured JSON report to stdout
  --help, -h             Show this help message and exit 0

Exit Codes:
  0    All active checks passed (and 0 skips in --mode full), real user state unchanged
  1    Check failure, skipped check in --mode full, cleanup failure, or real user state modified
  2    Invalid CLI arguments
  130  Aborted on SIGINT (after child process cleanup and temp dir removal)
  143  Aborted on SIGTERM (after child process cleanup and temp dir removal)
`);
}

function parseArgs(argv) {
  const opts = { mode: 'static', tier: 'all', json: false, help: false };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--help' || arg === '-h') {
      opts.help = true;
    } else if (arg === '--json') {
      opts.json = true;
    } else if (arg === '--mode') {
      const val = argv[i + 1];
      if (!val || val.startsWith('-')) {
        return { error: '--mode requires a value: static | full' };
      }
      if (val !== 'static' && val !== 'full') {
        return { error: `Invalid --mode "${val}" (expected static | full)` };
      }
      opts.mode = val;
      i += 1;
    } else if (arg === '--tier') {
      const val = argv[i + 1];
      if (!val || val.startsWith('-')) {
        return { error: '--tier requires a value: 1 | 2 | 3 | 4 | all' };
      }
      if (!['1', '2', '3', '4', 'all'].includes(val)) {
        return { error: `Invalid --tier "${val}" (expected 1 | 2 | 3 | 4 | all)` };
      }
      opts.tier = val;
      i += 1;
    } else {
      return { error: `Unknown argument: ${arg}` };
    }
  }
  return { opts };
}

function assertNodeVersion() {
  const [major, minor] = process.versions.node.split('.').map(Number);
  if (major < 22 || (major === 22 && minor < 5)) {
    throw new Error(`Node.js >=22.5 required, found ${process.versions.node}`);
  }
}

function formatHumanReport(report) {
  const lines = [];
  lines.push(`=== Inchwise E2E Report (mode=${report.mode}, tier=${report.tier}) ===`);
  for (const r of report.results) {
    const tag = r.status === 'PASS' ? 'PASS' : r.status === 'SKIP' ? 'SKIP' : 'FAIL';
    const info = r.status === 'FAIL' ? r.error : (r.detail || r.reason || '');
    lines.push(`[${tag}] [T${r.tier}] ${r.id} (${r.feature}) — ${r.title} (${r.durationMs}ms)`);
    if (info) lines.push(`       ${info}`);
  }
  lines.push('--- Summary ---');
  lines.push(`Total: ${report.summary.total} | PASS: ${report.summary.passed} | FAIL: ${report.summary.failed} | SKIP: ${report.summary.skipped}`);
  lines.push(`Real user state SHA-256 unchanged: ${report.safety.realStateUnchanged ? 'PASS' : 'FAIL'}`);
  if (!report.safety.realStateUnchanged) {
    lines.push(`Real state diffs: ${report.safety.realStateDiffs.join('; ')}`);
  }
  lines.push(`Temp workspace cleanup verified: ${report.safety.cleanupVerified ? 'PASS' : 'FAIL'}`);
  if (report.mode === 'full' && report.summary.skipped > 0) {
    lines.push(`Full-mode policy violation: ${report.summary.skipped} check(s) skipped (0 skips allowed in --mode full)`);
  }
  lines.push(`Result: ${report.ok ? 'PASS' : 'FAIL'}`);
  return `${lines.join('\n')}\n`;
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

  const realStateBefore = captureRealStateSet(REAL_HOME);
  const ctx = createIsolatedRunContext({ realHome: REAL_HOME, mode: opts.mode });

  let abortedSignal = null;
  let abortPromise = null;

  const onSignal = (signal) => {
    const exitCode = signal === 'SIGINT' ? 130 : 143;
    if (abortedSignal) {
      ctx.forceKillChildrenSync();
      ctx.cleanup();
      process.stderr.write(`Force aborted on ${signal}; cleaned up ${ctx.runRoot}\n`);
      process.exit(exitCode);
    }
    abortedSignal = signal;
    abortPromise = (async () => {
      await ctx.abortAndWaitChildren(signal);
      ctx.cleanup();
      process.stderr.write(`Aborted on ${signal}; cleaned up ${ctx.runRoot}\n`);
      process.exit(exitCode);
    })();
  };
  process.on('SIGINT', onSignal);
  process.on('SIGTERM', onSignal);

  const results = [];
  const startedAt = new Date().toISOString();
  const startMs = Date.now();
  let runError = null;

  try {
    const selectedTiers = opts.tier === 'all' ? ['1', '2', '3', '4'] : [opts.tier];
    for (const t of selectedTiers) {
      if (ctx.abortSignal.aborted) break;
      if (t === '1') results.push(...await runTier1(ctx));
      if (t === '2') results.push(...await runTier2(ctx));
      if (t === '3') results.push(...await runTier3(ctx));
      if (t === '4') results.push(...await runTier4(ctx, { realStateBefore }));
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
  }

  if (abortedSignal && abortPromise) {
    await abortPromise;
    return;
  }

  const cleanupVerified = ctx.cleanup() && !fs.existsSync(ctx.runRoot);
  const realStateAfter = captureRealStateSet(REAL_HOME);
  const stateCmp = compareStateFingerprints(realStateBefore, realStateAfter);

  const passed = results.filter((r) => r.status === 'PASS').length;
  const failed = results.filter((r) => r.status === 'FAIL').length;
  const skipped = results.filter((r) => r.status === 'SKIP').length;
  const fullModeSkipViolation = opts.mode === 'full' && skipped > 0;

  const ok = !runError
    && failed === 0
    && !fullModeSkipViolation
    && cleanupVerified
    && stateCmp.ok;

  const report = {
    ok,
    mode: opts.mode,
    tier: opts.tier,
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
    safety: {
      realStateUnchanged: stateCmp.ok,
      realStateDiffs: stateCmp.diffs,
      cleanupVerified,
      runRootRemoved: path.basename(ctx.runRoot),
    },
    results,
  };

  if (opts.json) {
    process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
  } else {
    process.stdout.write(formatHumanReport(report));
    if (runError) process.stderr.write(`Fatal error: ${runError}\n`);
  }

  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  process.stderr.write(`Fatal E2E runner error: ${err instanceof Error ? err.stack || err.message : String(err)}\n`);
  process.exit(1);
});
