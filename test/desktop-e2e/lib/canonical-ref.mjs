import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const FIXTURES_DIR = path.resolve(__dirname, '..', 'fixtures');
export const REPO_ROOT = path.resolve(__dirname, '..', '..', '..');
export const SWIFT_CANONICAL_PATH = path.join(REPO_ROOT, 'macos', 'Core', 'CanonicalJSON.swift');

function utf16Compare(a, b) {
  return a < b ? -1 : a > b ? 1 : 0;
}

function escapeJsonString(str) {
  let out = '"';
  let needsSlowPath = false;
  for (let i = 0; i < str.length; i += 1) {
    const code = str.charCodeAt(i);
    if (code < 0x20 || code === 0x22 || code === 0x5c) {
      needsSlowPath = true;
      break;
    }
  }
  if (!needsSlowPath) {
    return `"${str}"`;
  }
  for (const ch of str) {
    const cp = ch.codePointAt(0);
    switch (cp) {
      case 0x08: out += '\\b'; break;
      case 0x09: out += '\\t'; break;
      case 0x0a: out += '\\n'; break;
      case 0x0c: out += '\\f'; break;
      case 0x0d: out += '\\r'; break;
      case 0x22: out += '\\"'; break;
      case 0x5c: out += '\\\\'; break;
      default:
        if (cp <= 0x1f) {
          out += `\\u${cp.toString(16).padStart(4, '0')}`;
        } else {
          out += ch;
        }
    }
  }
  out += '"';
  return out;
}

function formatNumber(val) {
  if (!Number.isFinite(val)) return 'null';
  if (val === 0) return '0'; // covers -0
  if (Number.isSafeInteger(val)) return String(val);
  return String(val);
}

function encodeValue(value) {
  if (value === null || value === undefined) return 'null';
  if (typeof value === 'boolean') return value ? 'true' : 'false';
  if (typeof value === 'number') return formatNumber(value);
  if (typeof value === 'bigint') {
    if (value >= -9007199254740991n && value <= 9007199254740991n) {
      return value.toString(10);
    }
    return formatNumber(Number(value));
  }
  if (typeof value === 'string') return escapeJsonString(value);
  if (Array.isArray(value)) {
    const parts = [];
    for (let i = 0; i < value.length; i += 1) {
      parts.push(encodeValue(value[i]));
    }
    return `[${parts.join(',')}]`;
  }
  if (typeof value === 'object') {
    const keys = Object.keys(value)
      .filter((k) => value[k] !== undefined)
      .sort(utf16Compare);
    const parts = [];
    for (const k of keys) {
      parts.push(`${escapeJsonString(k)}:${encodeValue(value[k])}`);
    }
    return `{${parts.join(',')}}`;
  }
  return 'null';
}

export function canonicalStringify(value, { stripCoreMeta = false } = {}) {
  if (stripCoreMeta && value && typeof value === 'object' && !Array.isArray(value)) {
    const copy = {};
    for (const [k, v] of Object.entries(value)) {
      if (k === 'coreMeta') continue;
      copy[k] = v;
    }
    return encodeValue(copy);
  }
  return encodeValue(value);
}

export function canonicalStateHash(state) {
  const canonical = canonicalStringify(state, { stripCoreMeta: true });
  const digest = crypto.createHash('sha256').update(Buffer.from(canonical, 'utf8')).digest('hex');
  return `sha256:${digest}`;
}

export function computeSwiftCanonicalHash(stateJsonOrPath) {
  if (!fs.existsSync(SWIFT_CANONICAL_PATH)) {
    return { available: false, reason: 'CanonicalJSON.swift not found' };
  }
  const canonicalSwift = fs.readFileSync(SWIFT_CANONICAL_PATH, 'utf8');
  const jsonText = fs.existsSync(stateJsonOrPath) && !String(stateJsonOrPath).trim().startsWith('{')
    ? fs.readFileSync(stateJsonOrPath, 'utf8')
    : String(stateJsonOrPath);
  const b64 = Buffer.from(jsonText, 'utf8').toString('base64');

  const driver = `
${canonicalSwift}

let b64 = "${b64}"
let rawData = Data(base64Encoded: b64)!
let obj = try JSONSerialization.jsonObject(with: rawData) as! [String: Any]
print(CanonicalJSON.stateHash(for: obj))
`;
  try {
    const out = execFileSync('swift', ['-'], {
      input: driver,
      encoding: 'utf8',
      timeout: 30000,
    });
    return { available: true, hash: out.trim() };
  } catch (err) {
    return { available: false, reason: err instanceof Error ? err.message : String(err) };
  }
}

export function selfTest() {
  // Explorer 1 verified Swift CanonicalJSON vector
  const edgeVector = {
    protocol: 'media-workbench/core',
    schemaVersion: 2,
    hashAlgorithm: 'canonical-json-v1',
    stateId: '00000000-0000-4000-8000-000000000001',
    revision: 1,
    updatedAt: '2026-11-26T00:00:00Z',
    coreMeta: { stateHash: 'sha256:ignored', revision: 1 },
    utf16Edge: { '\uE000': 1, '🚀': 2, a: 3 },
    numbers: [0, -0.0, 0.1, 1e-7, 1e-6, 1e20, 1e21, 9007199254740991, 9007199254740993],
    strings: 'a/b"\\\u0008\t\n\u000C\r\u0001中文',
  };
  const expectedEdgeHash = 'sha256:01dc5e396a617e56de024756ebc57cc161fb3d6ababbd3c3c46d513612a490d6';
  const actualEdgeHash = canonicalStateHash(edgeVector);
  assert.equal(actualEdgeHash, expectedEdgeHash, 'CanonicalJSON edge vector hash mismatch');

  const checkedFixtures = [];
  for (const fileName of ['state-v2-valid.json', 'state-edge-unicode.json']) {
    const filePath = path.join(FIXTURES_DIR, fileName);
    const raw = fs.readFileSync(filePath, 'utf8');
    const parsed = JSON.parse(raw);
    const computed = canonicalStateHash(parsed);
    assert.ok(parsed.coreMeta?.stateHash, `${fileName} must define coreMeta.stateHash`);
    assert.equal(computed, parsed.coreMeta.stateHash, `${fileName} coreMeta.stateHash mismatch`);
    checkedFixtures.push({ fileName, hash: computed });
  }

  return {
    ok: true,
    edgeVectorHash: actualEdgeHash,
    checkedFixtures,
  };
}
