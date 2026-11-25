import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const E2E_DIR = path.resolve(__dirname, '..');
export const PROJECT_ROOT = path.resolve(E2E_DIR, '..', '..');
export const FIXTURES_DIR = path.join(E2E_DIR, 'fixtures');
export const DIST_APP_PATH = path.join(PROJECT_ROOT, 'dist-next', 'Inchwise.app');
export const DIST_BIN_PATH = path.join(DIST_APP_PATH, 'Contents', 'MacOS', 'Inchwise');

const MAX_STDIO_BYTES = 25 * 1024 * 1024;
let currentRunContext = null;

const SENSITIVE_ENV_PATTERNS = [
  /^TIKHUB/i,
  /^DEEPSEEK/i,
  /_API_KEY$/i,
  /_SECRET$/i,
  /^FEISHU_WEBHOOK/i,
  /^CUTLOOM_/i,
  /^INCHWISE_/i,
  /^SIDECAR_/i,
  /^MEDIAWORKBENCH_/i,
];

function makeAbortError(reason) {
  const msg = reason instanceof Error ? reason.message : String(reason || 'Aborted');
  return Object.assign(new Error(msg), { name: 'AbortError', code: 'ABORT_ERR' });
}

function terminateChildGroup(child, sig = 'SIGTERM') {
  if (!child || !child.pid) return;
  try {
    process.kill(-child.pid, sig);
  } catch {
    try {
      child.kill(sig);
    } catch {
      // already exited
    }
  }
}

/**
 * Read-only existence + stat + `shasum -a 256` fingerprint.
 * Never reads, parses, or logs the JSON contents of user state files.
 */
export function captureStateFingerprint(filePath) {
  let lst = null;
  try {
    lst = fs.lstatSync(filePath);
  } catch (err) {
    if (err && err.code === 'ENOENT') {
      return { path: filePath, exists: false, isSymlink: false, size: null, mtimeMs: null, sha256: null };
    }
    throw err;
  }

  const isSymlink = lst.isSymbolicLink();
  let size = lst.size;
  let mtimeMs = lst.mtimeMs;
  let sha256 = null;

  try {
    const st = fs.statSync(filePath);
    size = st.size;
    mtimeMs = st.mtimeMs;
    if (st.isFile()) {
      const out = execFileSync('shasum', ['-a', '256', filePath], { encoding: 'utf8', timeout: 10000 });
      sha256 = out.trim().split(/\s+/)[0] || null;
    }
  } catch {
    sha256 = null;
  }

  return { path: filePath, exists: true, isSymlink, size, mtimeMs, sha256 };
}

export function captureRealStateSet(realHome) {
  return {
    inchwiseState: captureStateFingerprint(path.join(realHome, 'Library', 'Application Support', 'Inchwise', 'state.json')),
    mediaWorkbenchState: captureStateFingerprint(path.join(realHome, 'Library', 'Application Support', 'MediaWorkbench', 'state.json')),
  };
}

export function compareStateFingerprints(before, after) {
  const diffs = [];
  for (const key of Object.keys(before)) {
    const b = before[key];
    const a = after[key];
    if (!a) {
      diffs.push(`${key}: missing post-run fingerprint`);
      continue;
    }
    for (const field of ['exists', 'isSymlink', 'size', 'mtimeMs', 'sha256']) {
      if (b[field] !== a[field]) {
        diffs.push(`${key}.${field} changed (${String(b[field])} -> ${String(a[field])})`);
      }
    }
  }
  return { ok: diffs.length === 0, diffs };
}

export function verifyTamperDetectorSelfCheck(runRoot) {
  const probeDir = fs.mkdtempSync(path.join(runRoot, 'tamper-probe-'));
  const sentinel = path.join(probeDir, 'sentinel-state.json');
  try {
    fs.writeFileSync(sentinel, '{"schemaVersion":2,"rev":1}\n', 'utf8');
    const before = { sentinel: captureStateFingerprint(sentinel) };
    assert.equal(before.sentinel.exists, true);
    assert.match(before.sentinel.sha256 || '', /^[0-9a-f]{64}$/);

    // Same-length mutation to prove SHA-256 detects content edits even if size were preserved
    fs.writeFileSync(sentinel, '{"schemaVersion":2,"rev":2}\n', 'utf8');
    const after = { sentinel: captureStateFingerprint(sentinel) };
    const cmp = compareStateFingerprints(before, after);
    assert.equal(cmp.ok, false, 'Tamper detector must fail when sentinel SHA-256 changes');
    assert.ok(cmp.diffs.some((d) => d.includes('sentinel.sha256 changed')), `Expected sha256 diff, got ${cmp.diffs.join('; ')}`);
    return { beforeHash: before.sentinel.sha256, afterHash: after.sentinel.sha256, diffs: cmp.diffs };
  } finally {
    fs.rmSync(probeDir, { recursive: true, force: true });
  }
}

function sanitizedBaseEnv() {
  const env = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (v === undefined) continue;
    if (SENSITIVE_ENV_PATTERNS.some((re) => re.test(k))) continue;
    env[k] = v;
  }
  return env;
}

export function createIsolatedRunContext({ realHome, mode }) {
  assert.ok(realHome && path.isAbsolute(realHome), 'REAL_HOME must be an absolute path');
  const runRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'inchwise-e2e-'));
  const homeDir = path.join(runRoot, 'home');
  const appSupportDir = path.join(homeDir, 'Library', 'Application Support');
  const tmpDir = path.join(runRoot, 'tmp');
  const supportDir = path.join(runRoot, 'support');
  const workspacesDir = path.join(runRoot, 'workspaces');
  const sidecarDir = path.join(runRoot, 'sidecar');
  const stubsDir = path.join(runRoot, 'stubs');

  for (const dir of [homeDir, appSupportDir, tmpDir, supportDir, workspacesDir, sidecarDir, stubsDir]) {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  }

  const repoSidecarConfig = path.join(PROJECT_ROOT, 'sidecar', 'config.json');
  const fallbackExampleConfig = path.join(PROJECT_ROOT, 'sidecar', 'config.example.json');
  const isolatedSidecarConfig = path.join(sidecarDir, 'config.json');
  if (fs.existsSync(repoSidecarConfig)) {
    fs.copyFileSync(repoSidecarConfig, isolatedSidecarConfig);
  } else if (fs.existsSync(fallbackExampleConfig)) {
    fs.copyFileSync(fallbackExampleConfig, isolatedSidecarConfig);
  } else {
    fs.writeFileSync(isolatedSidecarConfig, '{}\n', 'utf8');
  }

  const isolatedSidecarDB = path.join(sidecarDir, 'hub.db');
  const defaultWorkspace = path.join(workspacesDir, 'default');
  fs.mkdirSync(defaultWorkspace, { recursive: true, mode: 0o700 });

  const childEnv = {
    ...sanitizedBaseEnv(),
    HOME: homeDir,
    TMPDIR: tmpDir,
    INCHWISE_SUPPORT: supportDir,
    SIDECAR_CONFIG: isolatedSidecarConfig,
    SIDECAR_DB: isolatedSidecarDB,
    INCHWISE_ROOT: defaultWorkspace,
  };

  const abortController = new AbortController();
  const activeChildren = new Set();

  const abortAndWaitChildren = async (signalName = 'SIGTERM', graceMs = 1500) => {
    if (!abortController.signal.aborted) {
      abortController.abort(makeAbortError(`Aborted on ${signalName}`));
    }
    if (activeChildren.size === 0) return;

    for (const entry of [...activeChildren]) {
      terminateChildGroup(entry.child, 'SIGTERM');
    }

    const waitAllClosed = Promise.all([...activeChildren].map((entry) => entry.done));
    let timer = null;
    await Promise.race([
      waitAllClosed,
      new Promise((resolve) => {
        timer = setTimeout(resolve, graceMs);
        timer.unref?.();
      }),
    ]);
    if (timer) clearTimeout(timer);

    if (activeChildren.size > 0) {
      for (const entry of [...activeChildren]) {
        terminateChildGroup(entry.child, 'SIGKILL');
      }
      let killTimer = null;
      await Promise.race([
        Promise.all([...activeChildren].map((entry) => entry.done)),
        new Promise((resolve) => {
          killTimer = setTimeout(resolve, 500);
          killTimer.unref?.();
        }),
      ]);
      if (killTimer) clearTimeout(killTimer);
    }
  };

  const forceKillChildrenSync = () => {
    if (!abortController.signal.aborted) {
      abortController.abort(makeAbortError('Force aborted'));
    }
    for (const entry of [...activeChildren]) {
      terminateChildGroup(entry.child, 'SIGKILL');
    }
  };

  let seq = 0;
  let cleaned = false;

  const makeDir = (base, prefix) => {
    seq += 1;
    const target = path.join(base, `${prefix}-${seq}`);
    fs.mkdirSync(target, { recursive: true, mode: 0o700 });
    return target;
  };

  const ctx = {
    mode,
    realHome,
    runRoot,
    runRootBasename: path.basename(runRoot),
    homeDir,
    appSupportDir,
    tmpDir,
    supportDir,
    workspacesDir,
    sidecarDir,
    stubsDir,
    isolatedSidecarConfig,
    isolatedSidecarDB,
    defaultWorkspace,
    childEnv,
    abortSignal: abortController.signal,
    activeChildren,
    abortAndWaitChildren,
    forceKillChildrenSync,
    makeWorkspaceDir: (label = 'ws') => makeDir(workspacesDir, label),
    makeTempDir: (label = 'tmp') => makeDir(tmpDir, label),
    cleanup: () => {
      if (currentRunContext === ctx) currentRunContext = null;
      if (cleaned) return !fs.existsSync(runRoot);
      cleaned = true;
      try {
        fs.rmSync(runRoot, { recursive: true, force: true });
      } catch {
        // ignore and verify below
      }
      return !fs.existsSync(runRoot);
    },
  };

  currentRunContext = ctx;
  return ctx;
}

export async function runCmd(cmd, args = [], { cwd = PROJECT_ROOT, env, timeoutMs = 120000, input, signal } = {}) {
  const effectiveSignal = signal || currentRunContext?.abortSignal || null;
  if (effectiveSignal?.aborted) {
    throw makeAbortError(effectiveSignal.reason);
  }

  const start = Date.now();
  return new Promise((resolve, reject) => {
    let settled = false;
    let timedOut = false;
    let aborted = false;
    let maxBufferErr = null;
    let totalBytes = 0;
    const stdoutChunks = [];
    const stderrChunks = [];

    let resolveDone;
    const done = new Promise((res) => { resolveDone = res; });

    const child = spawn(cmd, args, {
      cwd,
      env: env || process.env,
      detached: true,
      stdio: [input !== undefined ? 'pipe' : 'ignore', 'pipe', 'pipe'],
    });

    const entry = { child, done };
    const registry = currentRunContext?.activeChildren;
    registry?.add(entry);

    let timeoutTimer = null;
    let killTimer = null;

    const escalateKill = () => {
      terminateChildGroup(child, 'SIGTERM');
      if (!killTimer) {
        killTimer = setTimeout(() => terminateChildGroup(child, 'SIGKILL'), 1000);
        killTimer.unref?.();
      }
    };

    const onAbort = () => {
      aborted = true;
      escalateKill();
    };

    if (effectiveSignal) {
      effectiveSignal.addEventListener('abort', onAbort, { once: true });
    }

    if (timeoutMs > 0) {
      timeoutTimer = setTimeout(() => {
        timedOut = true;
        escalateKill();
      }, timeoutMs);
      timeoutTimer.unref?.();
    }

    const collectChunk = (target, chunk) => {
      totalBytes += chunk.length;
      if (totalBytes > MAX_STDIO_BYTES) {
        if (!maxBufferErr) {
          maxBufferErr = Object.assign(new Error('stdout/stderr maxBuffer length exceeded'), {
            code: 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER',
          });
          escalateKill();
        }
        return;
      }
      target.push(chunk);
    };

    child.stdout?.on('data', (chunk) => collectChunk(stdoutChunks, chunk));
    child.stderr?.on('data', (chunk) => collectChunk(stderrChunks, chunk));

    if (input !== undefined && child.stdin) {
      child.stdin.on('error', () => {});
      child.stdin.end(input);
    }

    const cleanupListeners = () => {
      if (timeoutTimer) clearTimeout(timeoutTimer);
      if (killTimer) clearTimeout(killTimer);
      if (effectiveSignal) effectiveSignal.removeEventListener('abort', onAbort);
      registry?.delete(entry);
      resolveDone();
    };

    child.once('error', (err) => {
      if (settled) return;
      settled = true;
      cleanupListeners();
      if (aborted || effectiveSignal?.aborted) {
        reject(makeAbortError(effectiveSignal?.reason));
        return;
      }
      resolve({
        status: null,
        signal: null,
        stdout: Buffer.concat(stdoutChunks).toString('utf8'),
        stderr: Buffer.concat(stderrChunks).toString('utf8'),
        error: err,
        durationMs: Date.now() - start,
      });
    });

    child.once('close', (code, termSignal) => {
      if (settled) return;
      settled = true;
      cleanupListeners();
      if (aborted || effectiveSignal?.aborted) {
        reject(makeAbortError(effectiveSignal?.reason));
        return;
      }
      const timeoutErr = timedOut
        ? Object.assign(new Error(`Command timed out after ${timeoutMs}ms`), { code: 'ETIMEDOUT' })
        : null;
      resolve({
        status: code,
        signal: termSignal,
        stdout: Buffer.concat(stdoutChunks).toString('utf8'),
        stderr: Buffer.concat(stderrChunks).toString('utf8'),
        error: maxBufferErr || timeoutErr || null,
        durationMs: Date.now() - start,
      });
    });
  });
}

export function assertCmdExit(res, expectedStatus, label) {
  if (res.error) {
    throw new Error(`${label} failed to spawn/complete: ${res.error.message}`);
  }
  if (res.status !== expectedStatus) {
    throw new Error(
      `${label} exited ${res.status} (expected ${expectedStatus}, signal=${res.signal})\n` +
      `--- stdout ---\n${res.stdout.slice(0, 1500)}\n--- stderr ---\n${res.stderr.slice(0, 1500)}`
    );
  }
  return res;
}

export async function runCheck(ctx, { id, tier, feature, title, requiresFull = false }, fn) {
  if (ctx.abortSignal?.aborted) {
    throw makeAbortError(ctx.abortSignal.reason);
  }
  if (requiresFull && ctx.mode !== 'full') {
    return {
      id,
      tier,
      feature,
      title,
      status: 'SKIP',
      reason: 'skipped_requires_full_mode',
      durationMs: 0,
      detail: 'Skipped in --mode static (requires freshly built dist-next/Inchwise.app in --mode full)',
    };
  }
  const start = Date.now();
  try {
    const detail = await fn();
    if (ctx.abortSignal?.aborted) {
      throw makeAbortError(ctx.abortSignal.reason);
    }
    return {
      id,
      tier,
      feature,
      title,
      status: 'PASS',
      durationMs: Date.now() - start,
      detail: typeof detail === 'string' ? detail : (detail ? JSON.stringify(detail) : 'ok'),
    };
  } catch (err) {
    if (ctx.abortSignal?.aborted || err?.name === 'AbortError') {
      throw err;
    }
    return {
      id,
      tier,
      feature,
      title,
      status: 'FAIL',
      durationMs: Date.now() - start,
      error: err instanceof Error ? err.message : String(err),
    };
  }
}

export function snapshotDirListing(dir) {
  const items = [];
  if (!fs.existsSync(dir)) return items;
  const walk = (current) => {
    const entries = fs.readdirSync(current, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name));
    for (const entry of entries) {
      const full = path.join(current, entry.name);
      items.push(path.relative(dir, full));
      if (entry.isDirectory()) walk(full);
    }
  };
  walk(dir);
  return items;
}

export function isValidPngHeader(filePath) {
  try {
    const fd = fs.openSync(filePath, 'r');
    try {
      const buf = Buffer.alloc(8);
      const bytesRead = fs.readSync(fd, buf, 0, 8, 0);
      if (bytesRead !== 8) return false;
      return buf.equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]));
    } finally {
      fs.closeSync(fd);
    }
  } catch {
    return false;
  }
}

export function fileSize(filePath) {
  try {
    return fs.statSync(filePath).size;
  } catch {
    return -1;
  }
}

export function localDayOffset(offsetDays = 0) {
  const d = new Date();
  d.setDate(d.getDate() + offsetDays);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}
