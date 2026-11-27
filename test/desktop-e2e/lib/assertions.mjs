import assert from 'node:assert/strict';
import path from 'node:path';
import { canonicalStateHash } from './canonical-ref.mjs';

const REQUIRED_V2_ARRAYS = [
  'episodes',
  'releases',
  'accounts',
  'metricSnapshots',
  'assets',
  'draftVersions',
  'generationRuns',
  'proposals',
  'decisions',
];

export function assertStateV2Envelope(state, label = 'state') {
  assert.ok(state && typeof state === 'object' && !Array.isArray(state), `${label}: must be an object`);
  assert.equal(state.protocol, 'media-workbench/core', `${label}: protocol mismatch`);
  assert.equal(state.schemaVersion, 2, `${label}: schemaVersion must be 2`);
  assert.equal(state.hashAlgorithm, 'canonical-json-v1', `${label}: hashAlgorithm mismatch`);
  assert.equal(typeof state.stateId, 'string', `${label}: stateId must be string`);
  assert.ok(state.stateId.length > 0, `${label}: stateId must be non-empty`);
  assert.ok(Number.isInteger(state.revision) && state.revision >= 0, `${label}: revision must be integer >= 0`);
  assert.ok(state.coreMeta && typeof state.coreMeta === 'object', `${label}: coreMeta must exist`);
  assert.match(state.coreMeta.stateHash || '', /^sha256:[0-9a-f]{64}$/, `${label}: coreMeta.stateHash invalid`);
  for (const key of REQUIRED_V2_ARRAYS) {
    assert.ok(Array.isArray(state[key]), `${label}: missing required array "${key}"`);
  }
}

export function assertCanonicalParity(state, expectedHash = null, label = 'state') {
  const actual = canonicalStateHash(state);
  if (state.coreMeta?.stateHash) {
    assert.equal(actual, state.coreMeta.stateHash, `${label}: canonical hash != coreMeta.stateHash`);
  }
  if (expectedHash) {
    assert.equal(actual, expectedHash, `${label}: canonical hash != expectedHash`);
  }
  return actual;
}

export function assertNoSensitiveLeak(payload, forbiddenTokens = [], label = 'payload') {
  const text = typeof payload === 'string' ? payload : JSON.stringify(payload);
  const monidLivePrefix = ['monid', 'live', ''].join('_');
  assert.equal(text.includes(monidLivePrefix), false, `${label}: leaked monid live key prefix`);
  assert.equal(/\bsk-[A-Za-z0-9]{20,}\b/.test(text), false, `${label}: leaked sk- API key`);
  for (const token of forbiddenTokens) {
    if (!token) continue;
    assert.equal(text.includes(token), false, `${label}: leaked forbidden token "${token}"`);
  }
}

export async function assertThrowsAsync(fn, pattern = null, label = 'async call') {
  let threw = false;
  let caught = null;
  try {
    await fn();
  } catch (err) {
    threw = true;
    caught = err;
  }
  assert.equal(threw, true, `${label}: expected promise rejection, but resolved`);
  if (pattern instanceof RegExp) {
    assert.match(caught?.message || String(caught), pattern, `${label}: error mismatch`);
  } else if (typeof pattern === 'function') {
    assert.ok(pattern(caught), `${label}: error predicate failed (${caught?.message || caught})`);
  }
  return caught;
}

export function assertHttpStatus(res, expectedStatus, label = 'HTTP response') {
  const actual = res?.status;
  if (Array.isArray(expectedStatus)) {
    assert.ok(expectedStatus.includes(actual), `${label}: status ${actual} not in [${expectedStatus.join(', ')}]`);
  } else {
    assert.equal(actual, expectedStatus, `${label}: expected status ${expectedStatus}, got ${actual}`);
  }
}

export function assertNoPathTraversal(targetPath, baseDir, label = 'path') {
  const resolvedBase = path.resolve(baseDir);
  const resolvedTarget = path.resolve(targetPath);
  const rel = path.relative(resolvedBase, resolvedTarget);
  assert.ok(
    rel === '' || (!rel.startsWith('..') && !path.isAbsolute(rel)),
    `${label}: path escapes base directory (${resolvedTarget} outside ${resolvedBase})`,
  );
}
