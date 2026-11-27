import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const SENSITIVE_ENV_PATTERNS = [
  /^TIKHUB/i,
  /^DEEPSEEK/i,
  /^MONID/i,
  /_API_KEY$/i,
  /_SECRET$/i,
  /^FEISHU_WEBHOOK/i,
  /^CUTLOOM_/i,
  /^INCHWISE_/i,
  /^SIDECAR_/i,
  /^MEDIAWORKBENCH_/i,
];

const MAX_STDIO_BYTES = 25 * 1024 * 1024;

export function makeAbortError(reason) {
  const msg = reason instanceof Error ? reason.message : String(reason || 'Aborted');
  return Object.assign(new Error(msg), { name: 'AbortError', code: 'ABORT_ERR' });
}

export function sanitizedChildEnv(overrides = {}) {
  const env = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (v === undefined) continue;
    if (SENSITIVE_ENV_PATTERNS.some((re) => re.test(k))) continue;
    env[k] = v;
  }
  for (const [k, v] of Object.entries(overrides)) {
    if (v === undefined || v === null) {
      delete env[k];
    } else {
      env[k] = String(v);
    }
  }
  return env;
}

function terminateChildGroup(child, sig = 'SIGTERM') {
  if (!child || !child.pid) return;
  if (process.platform !== 'win32') {
    try {
      process.kill(-child.pid, sig);
      return;
    } catch {
      // fallback to direct child kill
    }
  }
  try {
    child.kill(sig);
  } catch {
    // already exited
  }
}

function restorePermissionsRecursive(targetPath) {
  let lst;
  try {
    lst = fs.lstatSync(targetPath);
  } catch {
    return;
  }
  if (lst.isSymbolicLink()) return;
  if (lst.isDirectory()) {
    try {
      fs.chmodSync(targetPath, 0o700);
    } catch {
      // best effort
    }
    let entries = [];
    try {
      entries = fs.readdirSync(targetPath, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      restorePermissionsRecursive(path.join(targetPath, entry.name));
    }
  } else if (lst.isFile()) {
    try {
      fs.chmodSync(targetPath, 0o600);
    } catch {
      // best effort
    }
  }
}

export function createSandbox({ prefix = 'inchwise-desktop-e2e-', realHome = os.homedir() } = {}) {
  const sandboxDir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  fs.chmodSync(sandboxDir, 0o700);

  const root = path.join(sandboxDir, 'root');
  const home = path.join(sandboxDir, 'home');
  const tmp = path.join(sandboxDir, 'tmp');
  const logs = path.join(sandboxDir, 'logs');
  const appSupport = path.join(home, 'Library', 'Application Support');
  const sidecarDir = path.join(sandboxDir, 'sidecar');

  for (const dir of [root, home, tmp, logs, appSupport, sidecarDir]) {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  }

  const abortController = new AbortController();
  const activeChildren = new Set();
  let seq = 0;
  let cleaned = false;

  const baseEnvOverrides = {
    HOME: home,
    USERPROFILE: home,
    APPDATA: appSupport,
    LOCALAPPDATA: appSupport,
    TMPDIR: tmp,
    TEMP: tmp,
    TMP: tmp,
    INCHWISE_ROOT: root,
    INCHWISE_SUPPORT: root,
    SIDECAR_DATA_DIR: sidecarDir,
  };

  const makeChildEnv = (overrides = {}) => sanitizedChildEnv({
    ...baseEnvOverrides,
    ...overrides,
  });

  const makeTempDir = (label = 'case') => {
    seq += 1;
    const dir = path.join(tmp, `${label}-${seq}`);
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    return dir;
  };

  const makeRootDir = (label = 'ws') => {
    seq += 1;
    const dir = path.join(root, `${label}-${seq}`);
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    return dir;
  };

  const spawnTracked = (cmd, args = [], { cwd = root, env, stdio = 'pipe' } = {}) => {
    if (abortController.signal.aborted) {
      throw makeAbortError(abortController.signal.reason);
    }
    let resolveDone;
    const done = new Promise((res) => { resolveDone = res; });
    const child = spawn(cmd, args, {
      cwd,
      env: env || makeChildEnv(),
      detached: process.platform !== 'win32',
      stdio,
    });
    const entry = { child, done };
    activeChildren.add(entry);
    const onClose = () => {
      activeChildren.delete(entry);
      resolveDone();
    };
    child.once('close', onClose);
    child.once('error', onClose);
    return child;
  };

  const runCmd = async (cmd, args = [], { cwd = root, env, timeoutMs = 60000, input, signal } = {}) => {
    const effectiveSignal = signal || abortController.signal;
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
        env: env || makeChildEnv(),
        detached: process.platform !== 'win32',
        stdio: [input !== undefined ? 'pipe' : 'ignore', 'pipe', 'pipe'],
      });

      const entry = { child, done };
      activeChildren.add(entry);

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

      const collect = (target, chunk) => {
        totalBytes += chunk.length;
        if (totalBytes > MAX_STDIO_BYTES) {
          if (!maxBufferErr) {
            maxBufferErr = Object.assign(new Error('stdout/stderr maxBuffer exceeded'), {
              code: 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER',
            });
            escalateKill();
          }
          return;
        }
        target.push(chunk);
      };

      child.stdout?.on('data', (c) => collect(stdoutChunks, c));
      child.stderr?.on('data', (c) => collect(stderrChunks, c));

      if (input !== undefined && child.stdin) {
        child.stdin.on('error', () => {});
        child.stdin.end(input);
      }

      const finish = () => {
        if (timeoutTimer) clearTimeout(timeoutTimer);
        if (killTimer) clearTimeout(killTimer);
        if (effectiveSignal) effectiveSignal.removeEventListener('abort', onAbort);
        activeChildren.delete(entry);
        resolveDone();
      };

      child.once('error', (err) => {
        if (settled) return;
        settled = true;
        finish();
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
        finish();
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
  };

  const abortAndWaitChildren = async (signalName = 'SIGTERM', graceMs = 1500) => {
    if (!abortController.signal.aborted) {
      abortController.abort(makeAbortError(`Aborted on ${signalName}`));
    }
    if (activeChildren.size === 0) return;

    for (const entry of [...activeChildren]) {
      terminateChildGroup(entry.child, 'SIGTERM');
    }
    const waitAll = Promise.all([...activeChildren].map((e) => e.done));
    let t = null;
    await Promise.race([
      waitAll,
      new Promise((resolve) => {
        t = setTimeout(resolve, graceMs);
        t.unref?.();
      }),
    ]);
    if (t) clearTimeout(t);

    if (activeChildren.size > 0) {
      for (const entry of [...activeChildren]) {
        terminateChildGroup(entry.child, 'SIGKILL');
      }
      let kt = null;
      await Promise.race([
        Promise.all([...activeChildren].map((e) => e.done)),
        new Promise((resolve) => {
          kt = setTimeout(resolve, 500);
          kt.unref?.();
        }),
      ]);
      if (kt) clearTimeout(kt);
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

  const cleanup = () => {
    forceKillChildrenSync();
    if (!cleaned) {
      cleaned = true;
      try {
        fs.rmSync(sandboxDir, { recursive: true, force: true });
      } catch (err) {
        if (err && (err.code === 'EACCES' || err.code === 'EPERM')) {
          restorePermissionsRecursive(sandboxDir);
          fs.rmSync(sandboxDir, { recursive: true, force: true });
        } else {
          throw err;
        }
      }
    }
    assert.equal(fs.existsSync(sandboxDir), false, `Sandbox directory still exists after cleanup: ${sandboxDir}`);
    return true;
  };

  return {
    realHome,
    sandboxDir,
    root,
    home,
    tmp,
    logs,
    appSupport,
    sidecarDir,
    abortSignal: abortController.signal,
    activeChildren,
    sanitizedChildEnv: makeChildEnv,
    makeTempDir,
    makeRootDir,
    spawnTracked,
    runCmd,
    abortAndWaitChildren,
    forceKillChildrenSync,
    cleanup,
  };
}
