import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const BINARY_EXTENSIONS = new Set([
  '.png', '.jpg', '.jpeg', '.webp', '.gif', '.ico', '.icns', '.car',
  '.mp4', '.mov', '.webm', '.wav', '.mp3', '.woff', '.woff2', '.ttf',
  '.zip', '.tar', '.gz', '.db', '.sqlite',
]);

/**
 * Computes raw byte SHA-256 without parsing or logging file contents.
 */
function hashFileBytesSync(filePath) {
  const hash = crypto.createHash('sha256');
  const fd = fs.openSync(filePath, 'r');
  try {
    const buf = Buffer.allocUnsafe(64 * 1024);
    while (true) {
      const n = fs.readSync(fd, buf, 0, buf.length, null);
      if (n <= 0) break;
      hash.update(n === buf.length ? buf : buf.subarray(0, n));
    }
    return hash.digest('hex');
  } finally {
    fs.closeSync(fd);
  }
}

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
      sha256 = hashFileBytesSync(filePath);
    }
  } catch {
    sha256 = null;
  }

  return { path: filePath, exists: true, isSymlink, size, mtimeMs, sha256 };
}

export function captureRealStateSet(realHome = os.homedir()) {
  const set = {
    inchwiseState: captureStateFingerprint(
      path.join(realHome, 'Library', 'Application Support', 'Inchwise', 'state.json'),
    ),
    mediaWorkbenchState: captureStateFingerprint(
      path.join(realHome, 'Library', 'Application Support', 'MediaWorkbench', 'state.json'),
    ),
  };
  if (process.platform === 'win32' && process.env.APPDATA) {
    set.winInchwiseState = captureStateFingerprint(path.join(process.env.APPDATA, 'Inchwise', 'state.json'));
  }
  return set;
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

export function verifyTamperDetectorSelfCheck(tempDir) {
  const probeDir = fs.mkdtempSync(path.join(tempDir, 'tamper-probe-'));
  const sentinel = path.join(probeDir, 'sentinel-state.json');
  try {
    fs.writeFileSync(sentinel, '{"schemaVersion":2,"rev":1}\n', 'utf8');
    const before = { sentinel: captureStateFingerprint(sentinel) };
    assert.equal(before.sentinel.exists, true);
    assert.match(before.sentinel.sha256 || '', /^[0-9a-f]{64}$/);

    // Same-length byte edit to prove SHA-256 detects tampering even when size matches.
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

export function buildSecretRules() {
  const monidPrefix = ['monid', 'live', ''].join('_');
  const realKeyPath = ['\\.config', 'inchwise-dev', 'monid_api_key'].join('/');
  const awsPrefix = ['AK', 'IA'].join('');
  const ghPrefix = ['gh', 'p_'].join('');
  return [
    { name: 'monid-live-prefix', regex: new RegExp(monidPrefix + '(?!mock_placeholder_\\d+(?![A-Za-z0-9_-]))[A-Za-z0-9_-]{1,}(?![A-Za-z0-9_-])', 'g') },
    { name: 'openai-or-deepseek-key', regex: /\bsk-(?!(?:(?:proj|ant|svcacct)-)?mock-placeholder-\d+(?![A-Za-z0-9_-]))(?:proj-|ant-|svcacct-)?[A-Za-z0-9_-]{20,}(?![A-Za-z0-9_-])/g },
    { name: 'real-monid-key-path', regex: new RegExp(realKeyPath, 'g') },
    { name: 'aws-access-key', regex: new RegExp(awsPrefix + '[0-9A-Z]{16}', 'g') },
    { name: 'github-pat', regex: new RegExp(ghPrefix + '[A-Za-z0-9]{36}', 'g') },
  ];
}

function maskFinding(raw) {
  if (raw.length <= 8) return '***';
  return `${raw.slice(0, 4)}...${raw.slice(-2)}`;
}

export function scanDirectoryForSecrets(dir) {
  const rules = buildSecretRules();
  const findings = [];
  let filesScanned = 0;

  const walk = (current) => {
    const entries = fs.readdirSync(current, { withFileTypes: true })
      .sort((a, b) => a.name.localeCompare(b.name));
    for (const entry of entries) {
      if (entry.name === 'node_modules' || entry.name === '.git') continue;
      const full = path.join(current, entry.name);
      if (entry.isSymbolicLink()) continue;
      if (entry.isDirectory()) {
        walk(full);
        continue;
      }
      if (!entry.isFile()) continue;
      const ext = path.extname(entry.name).toLowerCase();
      if (BINARY_EXTENSIONS.has(ext)) continue;

      filesScanned += 1;
      const content = fs.readFileSync(full, 'utf8');
      const lines = content.split(/\r?\n/);
      for (let idx = 0; idx < lines.length; idx += 1) {
        const line = lines[idx];
        for (const rule of rules) {
          rule.regex.lastIndex = 0;
          let m;
          while ((m = rule.regex.exec(line)) !== null) {
            findings.push({
              file: path.relative(dir, full) || path.basename(full),
              line: idx + 1,
              rule: rule.name,
              masked: maskFinding(m[0]),
            });
          }
        }
      }
    }
  };

  if (fs.existsSync(dir)) {
    walk(dir);
  }

  return {
    ok: findings.length === 0,
    filesScanned,
    findings,
  };
}

export const scanRepoNoSecretLeaks = scanDirectoryForSecrets;
