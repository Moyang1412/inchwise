import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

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

const LEGACY_READONLY_ARRAYS = [
  'items',
  'metrics',
  'contentRecords',
  'reviews',
  'platformVariants',
];

const DOMAIN_STATE_KEYS = [
  'accounts',
  'platformBindings',
  'accountSnapshots',
  'followerWorks',
  'followerWorksLists',
  'workReviews',
  'benchmarkAccounts',
  'publishSchedules',
  'coreMeta',
];

function cloneJson(obj) {
  return JSON.parse(JSON.stringify(obj));
}

export function atomicWriteState(rootDir, state, { canonical }) {
  if (!fs.existsSync(rootDir)) {
    fs.mkdirSync(rootDir, { recursive: true, mode: 0o700 });
    if (process.platform !== 'win32') {
      fs.chmodSync(rootDir, 0o700);
    }
  }
  const next = cloneJson(state);
  const hash = canonical.canonicalStateHash(next);
  next.coreMeta = {
    ...(next.coreMeta || {}),
    protocol: next.protocol,
    schemaVersion: next.schemaVersion,
    hashAlgorithm: next.hashAlgorithm,
    stateId: next.stateId,
    revision: next.revision,
    updatedAt: next.updatedAt,
    stateHash: hash,
  };
  const payload = `${JSON.stringify(next, null, 2)}\n`;
  const tmpName = `.state-${process.pid}-${Date.now()}-${crypto.randomBytes(4).toString('hex')}.tmp`;
  const tmpPath = path.join(rootDir, tmpName);
  const targetPath = path.join(rootDir, 'state.json');

  const fd = fs.openSync(tmpPath, 'w', 0o600);
  try {
    fs.writeFileSync(fd, payload, 'utf8');
    fs.fsyncSync(fd);
  } finally {
    fs.closeSync(fd);
  }
  if (process.platform !== 'win32') {
    fs.chmodSync(tmpPath, 0o600);
  }
  fs.renameSync(tmpPath, targetPath);
  return { targetPath, state: next, hash };
}

function migrateV1ToV2(v1State, canonical) {
  const nowIso = '2026-11-26T06:00:00Z';
  const stateId = v1State.stateId || '55555555-6666-4777-8888-999999999999';
  const revision = Number.isInteger(v1State.revision) ? v1State.revision : 1;
  const migrated = {
    ...cloneJson(v1State),
    protocol: 'media-workbench/core',
    schemaVersion: 2,
    hashAlgorithm: 'canonical-json-v1',
    stateId,
    revision,
    updatedAt: v1State.updatedAt || nowIso,
  };
  for (const key of REQUIRED_V2_ARRAYS) {
    if (!Array.isArray(migrated[key])) {
      migrated[key] = [];
    }
  }
  for (const key of LEGACY_READONLY_ARRAYS) {
    if (!Array.isArray(migrated[key])) {
      migrated[key] = [];
    }
  }
  migrated.coreMeta = {
    protocol: migrated.protocol,
    schemaVersion: 2,
    hashAlgorithm: 'canonical-json-v1',
    stateId,
    revision,
    updatedAt: migrated.updatedAt,
    stateHash: canonical.canonicalStateHash(migrated),
  };
  return migrated;
}

function reverseKeysRecursive(value) {
  if (Array.isArray(value)) {
    return value.map(reverseKeysRecursive);
  }
  if (value && typeof value === 'object') {
    const out = {};
    for (const key of Object.keys(value).reverse()) {
      out[key] = reverseKeysRecursive(value[key]);
    }
    return out;
  }
  return value;
}

function pruneBackups(backupsDir, { nowMs, maxCount = 20, maxDays = 14, maxBytes = 200_000_000 }) {
  const entries = fs.readdirSync(backupsDir)
    .filter((name) => name.endsWith('.json') && !name.startsWith('.'))
    .map((name) => {
      const fullPath = path.join(backupsDir, name);
      const stat = fs.statSync(fullPath);
      return { name, fullPath, mtimeMs: stat.mtimeMs, size: stat.size };
    })
    .sort((a, b) => b.mtimeMs - a.mtimeMs);

  const keep = new Set();
  const keptByDay = new Set();
  const dayMs = 86_400_000;
  const nowDate = new Date(nowMs);
  const todayStartMs = Date.UTC(nowDate.getUTCFullYear(), nowDate.getUTCMonth(), nowDate.getUTCDate());
  const earliestDayMs = todayStartMs - (maxDays - 1) * dayMs;

  // Keep newest maxCount backups
  for (let i = 0; i < entries.length && i < maxCount; i += 1) {
    keep.add(entries[i].name);
    const dayKey = new Date(entries[i].mtimeMs).toISOString().slice(0, 10);
    keptByDay.add(dayKey);
  }
  // Keep 1 per day within [today - (maxDays - 1) .. today] inclusive (14 calendar days)
  for (const entry of entries) {
    const entryDate = new Date(entry.mtimeMs);
    const entryDayStartMs = Date.UTC(entryDate.getUTCFullYear(), entryDate.getUTCMonth(), entryDate.getUTCDate());
    if (entryDayStartMs < earliestDayMs || entryDayStartMs > todayStartMs) continue;
    const dayKey = entryDate.toISOString().slice(0, 10);
    if (!keptByDay.has(dayKey)) {
      keep.add(entry.name);
      keptByDay.add(dayKey);
    }
  }

  // Enforce cumulative byte cap (keep newest first)
  let totalBytes = 0;
  const finalKeep = new Set();
  for (const entry of entries) {
    if (!keep.has(entry.name)) continue;
    if (totalBytes + entry.size <= maxBytes || finalKeep.size === 0) {
      finalKeep.add(entry.name);
      totalBytes += entry.size;
    }
  }

  const deleted = [];
  for (const entry of entries) {
    if (!finalKeep.has(entry.name)) {
      fs.unlinkSync(entry.fullPath);
      deleted.push(entry.name);
    }
  }
  return { kept: [...finalKeep], deleted, totalBytes };
}

export function recoverStateFromWorkspace(rootDir, { canonical, assertApi }) {
  const statePath = path.join(rootDir, 'state.json');
  const checkpointPath = path.join(rootDir, 'recovery-checkpoint.json');
  const backupsDir = path.join(rootDir, 'backups');

  const candidates = [];
  if (fs.existsSync(checkpointPath)) candidates.push(checkpointPath);
  if (fs.existsSync(backupsDir)) {
    for (const f of fs.readdirSync(backupsDir)) {
      if (f.endsWith('.json') && !f.startsWith('.')) {
        candidates.push(path.join(backupsDir, f));
      }
    }
  }

  let best = null;
  for (const candidatePath of candidates) {
    try {
      const parsed = JSON.parse(fs.readFileSync(candidatePath, 'utf8'));
      assertApi.stateV2Envelope(parsed, candidatePath);
      if (parsed.coreMeta?.revision !== undefined && parsed.revision !== parsed.coreMeta.revision) {
        continue;
      }
      const computed = canonical.canonicalStateHash(parsed);
      if (computed !== parsed.coreMeta.stateHash) continue;
      if (!best || parsed.revision > best.parsed.revision) {
        best = { candidatePath, parsed };
      }
    } catch {
      // skip invalid backup candidate
    }
  }

  if (!best) {
    throw new Error('No valid backup candidate found for corrupt state recovery');
  }

  let quarantinePath = null;
  if (fs.existsSync(statePath)) {
    quarantinePath = path.join(rootDir, `corrupt-${Date.now()}-${crypto.randomBytes(4).toString('hex')}.json`);
    fs.copyFileSync(statePath, quarantinePath);
  }
  atomicWriteState(rootDir, best.parsed, { canonical });
  return { restoredRevision: best.parsed.revision, source: best.candidatePath, quarantinePath };
}

export const cases = [
  // ======================== FI-01 Tier 1 ========================
  {
    id: 'FI-01-T1-01',
    feature: 'FI-01',
    tier: 1,
    title: 'v2 envelope, domain entities, and legacy read-only arrays validation',
    tags: ['state', 'v2-schema'],
    async run(ctx) {
      const stateV2 = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      ctx.assert.stateV2Envelope(stateV2, 'state-v2-valid.json');
      ctx.assert.canonicalParity(stateV2, null, 'state-v2-valid.json');

      for (const key of DOMAIN_STATE_KEYS) {
        assert.ok(Object.prototype.hasOwnProperty.call(stateV2, key), `Missing domain key "${key}"`);
      }
      assert.equal(Array.isArray(stateV2.accounts), true);
      assert.equal(typeof stateV2.platformBindings, 'object');
      assert.equal(Array.isArray(stateV2.accountSnapshots), true);
      assert.equal(typeof stateV2.followerWorks, 'object');
      assert.equal(typeof stateV2.followerWorksLists, 'object');
      assert.equal(typeof stateV2.workReviews, 'object');
      assert.equal(Array.isArray(stateV2.benchmarkAccounts), true);
      assert.equal(Array.isArray(stateV2.publishSchedules), true);

      for (const legacyKey of LEGACY_READONLY_ARRAYS) {
        assert.equal(Array.isArray(stateV2[legacyKey]), true, `Missing legacy array "${legacyKey}"`);
      }

      if (ctx.mode === 'app' && ctx.appDriver.appBin) {
        const spec = await ctx.appDriver.verifyBinaryLaunchContract();
        assert.deepEqual(spec.args, ['--root', ctx.sandboxRoot]);
      }
      return `validated ${DOMAIN_STATE_KEYS.length} domain keys + ${REQUIRED_V2_ARRAYS.length} v2 + ${LEGACY_READONLY_ARRAYS.length} legacy arrays`;
    },
  },
  {
    id: 'FI-01-T1-02',
    feature: 'FI-01',
    tier: 1,
    title: 'Core business entities round-trip in isolated sandbox state.json',
    tags: ['state', 'roundtrip'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi01-roundtrip');
      const base = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      base.revision += 1;
      base.accounts.push({
        id: 'acc_dy_mock_02',
        brand: '示例品牌B',
        platform: '抖音',
        displayName: '抖音创作者二号',
        handle: 'douyin_mock_02',
        url: 'https://www.douyin.com/user/MS4wLjABAAAAmock02',
        enabled: true,
        status: 'active',
        notes: '新绑定账号',
        ownerScope: 'owned',
        sourceKind: 'api',
        sourceRef: 'tikhub',
      });
      base.platformBindings.acc_dy_mock_02 = { id: 'MS4wLjABAAAAmock02', platform: '抖音' };
      base.accountSnapshots.push({
        id: 'snap_002',
        accountId: 'acc_dy_mock_02',
        date: '2026-11-26',
        followers: 45200,
        views: 980000,
        likes: 34500,
        works: 52,
        source: 'api',
        capturedAt: '2026-11-26T09:00:00Z',
        status: 'active',
      });
      base.followerWorks.acc_dy_mock_02 = [{ id: '7440000000000000099', title: '抖音测试作品', views: 32000 }];
      base.workReviews['7440000000000000099'] = { shortcomings: '节奏可更快', improvements: '缩短片头', updatedAt: '2026-11-26T09:30:00Z' };
      base.benchmarkAccounts.push({ id: 'bench_acc_02', platform: 'TikTok', binding: 'tiktok_mock_01', name: 'MockTikTokCreator' });
      base.publishSchedules.push({
        id: 'sched_002',
        title: '双平台周更',
        brand: '示例品牌B',
        platforms: ['抖音', 'TikTok'],
        scheduledDay: '2026-11-29',
        status: '已排期',
        notes: '',
        benchmarkVideoID: null,
        linkedWorkID: null,
      });

      const { targetPath, hash } = atomicWriteState(rootDir, base, { canonical: ctx.canonical });
      const reloaded = JSON.parse(fs.readFileSync(targetPath, 'utf8'));
      ctx.assert.stateV2Envelope(reloaded, 'reloaded-state');
      ctx.assert.canonicalParity(reloaded, hash, 'reloaded-state');
      assert.equal(reloaded.accounts.length, 3);
      assert.equal(reloaded.publishSchedules.length, 2);
      assert.equal(reloaded.benchmarkAccounts.length, 2);
      assert.equal(reloaded.workReviews['7440000000000000099'].improvements, '缩短片头');

      const swift = ctx.canonical.computeSwiftCanonicalHash(targetPath);
      if (swift.available) {
        assert.equal(swift.hash, hash, 'Swift hash mismatch after round-trip');
      }
      return `round-trip lossless (${hash.slice(0, 18)}...)`;
    },
  },
  {
    id: 'FI-01-T1-03',
    feature: 'FI-01',
    tier: 1,
    title: 'Unknown extraCompatField and scheduleSlots passthrough & hash sensitivity',
    tags: ['state', 'passthrough'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi01-extra');
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      state.scheduleSlots = [{ id: 'slot_legacy_01', day: '2026-11-30', platform: 'B站' }];
      const { targetPath, hash: hashBefore } = atomicWriteState(rootDir, state, { canonical: ctx.canonical });
      const read1 = JSON.parse(fs.readFileSync(targetPath, 'utf8'));
      assert.deepEqual(read1.extraCompatField, state.extraCompatField);
      assert.deepEqual(read1.scheduleSlots, state.scheduleSlots);

      read1.extraCompatField.preservedNumber = 99.25;
      const { targetPath: path2, hash: hashAfter } = atomicWriteState(rootDir, read1, { canonical: ctx.canonical });
      const read2 = JSON.parse(fs.readFileSync(path2, 'utf8'));
      assert.notEqual(hashBefore, hashAfter, 'Mutating unknown extra field must update stateHash');
      assert.equal(read2.extraCompatField.preservedNumber, 99.25);
      assert.deepEqual(read2.scheduleSlots, state.scheduleSlots);
      return 'extraCompatField + scheduleSlots preserved verbatim and included in hash';
    },
  },
  {
    id: 'FI-01-T1-04',
    feature: 'FI-01',
    tier: 1,
    title: 'All 8 platform bindings & AccountRecord UTF-8 normalization',
    tags: ['state', 'platforms'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi01-8plat');
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const platforms = ['B站', '小红书', '抖音', '视频号', 'YouTube', 'X', 'Instagram', 'TikTok'];
      state.accounts = platforms.map((platform, idx) => ({
        id: `acc_plat_${idx + 1}`,
        brand: '品牌中文Brand',
        platform,
        displayName: `创作者_${platform}`,
        handle: `handle_${idx + 1}`,
        url: `https://example.com/${idx + 1}`,
        enabled: true,
        status: 'active',
        notes: '',
        ownerScope: 'owned',
      }));
      state.platformBindings = Object.fromEntries(
        platforms.map((platform, idx) => [`acc_plat_${idx + 1}`, { id: `bind_${idx + 1}`, platform }]),
      );

      const { targetPath, hash } = atomicWriteState(rootDir, state, { canonical: ctx.canonical });
      const reloaded = JSON.parse(fs.readFileSync(targetPath, 'utf8'));
      assert.equal(reloaded.accounts.length, 8);
      for (const platform of platforms) {
        assert.ok(reloaded.accounts.some((a) => a.platform === platform), `Missing platform ${platform}`);
      }
      ctx.assert.canonicalParity(reloaded, hash, '8-platform-state');
      return '8 platforms serialized and reloaded with UTF-8 fidelity';
    },
  },
  {
    id: 'FI-01-T1-05',
    feature: 'FI-01',
    tier: 1,
    title: 'Legacy v1 state migration to v2 envelope without dropping legacy arrays',
    tags: ['state', 'migration'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi01-v1-migrate');
      const v1 = {
        version: 1,
        accounts: [{ id: 'acc_legacy_1', brand: 'Legacy', platform: 'B站', displayName: 'OldCreator' }],
        items: [{ id: 'legacy_item_1', title: 'V1 Work' }],
        metrics: [{ id: 'legacy_metric_1', followers: 3200 }],
      };
      const v2 = migrateV1ToV2(v1, ctx.canonical);
      ctx.assert.stateV2Envelope(v2, 'migrated-v1');
      ctx.assert.canonicalParity(v2, null, 'migrated-v1');
      assert.equal(v2.items.length, 1);
      assert.equal(v2.metrics.length, 1);
      assert.equal(v2.accounts.length, 1);

      const { targetPath } = atomicWriteState(rootDir, v2, { canonical: ctx.canonical });
      const reloaded = JSON.parse(fs.readFileSync(targetPath, 'utf8'));
      ctx.assert.stateV2Envelope(reloaded, 'migrated-v1-reloaded');
      return 'v1 -> v2 envelope migration preserved legacy items/metrics';
    },
  },

  // ======================== FI-02 Tier 1 ========================
  {
    id: 'FI-02-T1-01',
    feature: 'FI-02',
    tier: 1,
    title: 'Top-level coreMeta stripping invariance vs Swift CanonicalJSON',
    tags: ['canonical', 'coremeta'],
    async run(ctx) {
      const fixturePath = path.join(ctx.fixturesDir, 'state-v2-valid.json');
      const base = JSON.parse(fs.readFileSync(fixturePath, 'utf8'));
      const expected = base.coreMeta.stateHash;

      const mutated = cloneJson(base);
      mutated.coreMeta.updatedAt = '2099-01-01T00:00:00Z';
      mutated.coreMeta.revision = 9999;
      mutated.coreMeta.updatedBy = { kind: 'mutated', id: 'other' };
      mutated.coreMeta.stateHash = 'sha256:0000000000000000000000000000000000000000000000000000000000000000';

      const actual = ctx.canonical.canonicalStateHash(mutated);
      assert.equal(actual, expected);

      const swift = ctx.canonical.computeSwiftCanonicalHash(JSON.stringify(mutated));
      if (swift.available) {
        assert.equal(swift.hash, expected, 'Swift CanonicalJSON must strip top-level coreMeta identically');
      }
      return `coreMeta invariance verified (${expected.slice(0, 18)}...)`;
    },
  },
  {
    id: 'FI-02-T1-02',
    feature: 'FI-02',
    tier: 1,
    title: 'UTF-16 code-unit key ordering (BMP vs surrogate pair Emoji)',
    tags: ['canonical', 'utf16'],
    async run(ctx) {
      const edgePath = path.join(ctx.fixturesDir, 'state-edge-unicode.json');
      const edge = JSON.parse(fs.readFileSync(edgePath, 'utf8'));
      const canonicalStr = ctx.canonical.canonicalStringify(edge.utf16Edge);
      assert.equal(canonicalStr, '{"a":3,"🚀":2,"\uE000":1}', 'UTF-16 sort order must place surrogate pair 🚀 before \\uE000');

      const actualHash = ctx.canonical.canonicalStateHash(edge);
      assert.equal(actualHash, edge.coreMeta.stateHash);

      const swift = ctx.canonical.computeSwiftCanonicalHash(edgePath);
      if (swift.available) {
        assert.equal(swift.hash, edge.coreMeta.stateHash, 'Swift UTF-16 key ordering hash mismatch');
      }
      return `UTF-16 order verified: ${canonicalStr}`;
    },
  },
  {
    id: 'FI-02-T1-03',
    feature: 'FI-02',
    tier: 1,
    title: 'JS safe integer boundary [-9007199254740991, 9007199254740991] formatting',
    tags: ['canonical', 'integers'],
    async run(ctx) {
      const vec = {
        protocol: 'media-workbench/core',
        schemaVersion: 2,
        hashAlgorithm: 'canonical-json-v1',
        stateId: 'safe-int-test',
        revision: 1,
        maxSafe: 9007199254740991,
        minSafe: -9007199254740991,
        unsafeEven: 9007199254740992,
        unsafeBigInt: 9007199254740993n,
      };
      const encoded = ctx.canonical.canonicalStringify(vec);
      assert.ok(encoded.includes('"maxSafe":9007199254740991'));
      assert.ok(encoded.includes('"minSafe":-9007199254740991'));
      assert.ok(encoded.includes('"unsafeEven":9007199254740992'));
      // 9007199254740993n coerces to Number -> 9007199254740992 in IEEE-754 f64
      assert.ok(encoded.includes('"unsafeBigInt":9007199254740992'));

      const jsonForSwift = JSON.stringify({
        maxSafe: 9007199254740991,
        minSafe: -9007199254740991,
        unsafeEven: 9007199254740992,
      });
      const jsHash = ctx.canonical.canonicalStateHash(JSON.parse(jsonForSwift));
      const swift = ctx.canonical.computeSwiftCanonicalHash(jsonForSwift);
      if (swift.available) {
        assert.equal(swift.hash, jsHash, 'Swift safe-integer boundary hash mismatch');
      }
      return 'safe integer vs f64 boundary formatting verified';
    },
  },
  {
    id: 'FI-02-T1-04',
    feature: 'FI-02',
    tier: 1,
    title: 'ECMAScript double formatting, unescaped "/", and control escaping',
    tags: ['canonical', 'ecma-float', 'escaping'],
    async run(ctx) {
      const res = ctx.canonical.selfTest();
      assert.equal(res.ok, true);

      const sample = {
        zero: 0,
        negZero: -0,
        tenth: 0.1,
        sciNeg7: 1e-7,
        fixedNeg6: 1e-6,
        fixedPos20: 1e20,
        sciPos21: 1e21,
        slashAndCtrl: 'https://a/b"\\\b\t\n\f\r\u0001',
      };
      const str = ctx.canonical.canonicalStringify(sample);
      assert.ok(str.includes('"negZero":0'));
      assert.ok(str.includes('"sciNeg7":1e-7'));
      assert.ok(str.includes('"fixedNeg6":0.000001'));
      assert.ok(str.includes('"sciPos21":1e+21'));
      assert.ok(str.includes('"https://a/b\\"\\\\\\b\\t\\n\\f\\r\\u0001"'), `Unexpected escaping: ${str}`);
      assert.equal(str.includes('\\/'), false, 'Forward slash must NOT be escaped');

      const swift = ctx.canonical.computeSwiftCanonicalHash(JSON.stringify(sample));
      if (swift.available) {
        assert.equal(swift.hash, ctx.canonical.canonicalStateHash(sample));
      }
      return `ECMA float + unescaped '/' + control escape parity ok`;
    },
  },
  {
    id: 'FI-02-T1-05',
    feature: 'FI-02',
    tier: 1,
    title: 'Key-reordered and CRLF pretty-printed state hash equivalence',
    tags: ['canonical', 'determinism'],
    async run(ctx) {
      const raw = fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8');
      const parsed = JSON.parse(raw);
      const reversed = reverseKeysRecursive(parsed);
      const prettyCrlf = JSON.stringify(reversed, null, 4).replace(/\n/g, '\r\n');

      const hashReordered = ctx.canonical.canonicalStateHash(JSON.parse(prettyCrlf));
      assert.equal(hashReordered, parsed.coreMeta.stateHash);

      const swift = ctx.canonical.computeSwiftCanonicalHash(prettyCrlf);
      if (swift.available) {
        assert.equal(swift.hash, parsed.coreMeta.stateHash);
      }
      return 'reordered + CRLF payload produces bit-identical hash';
    },
  },

  // ======================== FI-03 Tier 1 ========================
  {
    id: 'FI-03-T1-01',
    feature: 'FI-03',
    tier: 1,
    title: 'Atomic temp-write + fsync + rename with 0o700 dir and 0o600 file perms',
    tags: ['persistence', 'atomic', 'permissions'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-atomic');
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const { targetPath, hash } = atomicWriteState(rootDir, state, { canonical: ctx.canonical });

      const entries = fs.readdirSync(rootDir);
      assert.deepEqual(entries, ['state.json'], `Expected no leftover temp files, found ${entries.join(',')}`);
      if (process.platform !== 'win32') {
        const dirMode = fs.statSync(rootDir).mode & 0o777;
        const fileMode = fs.statSync(targetPath).mode & 0o777;
        assert.equal(dirMode, 0o700, `Expected 0o700 root dir, got 0o${dirMode.toString(8)}`);
        assert.equal(fileMode, 0o600, `Expected 0o600 state.json, got 0o${fileMode.toString(8)}`);
      }
      const reloaded = JSON.parse(fs.readFileSync(targetPath, 'utf8'));
      ctx.assert.canonicalParity(reloaded, hash, 'atomic-state');
      return 'atomic fsync+rename + 0700/0600 permissions verified';
    },
  },
  {
    id: 'FI-03-T1-02',
    feature: 'FI-03',
    tier: 1,
    title: 'Exclusive non-blocking state.lock contention and stale-PID reclamation',
    tags: ['persistence', 'locking'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-lock');
      const lockPath = path.join(rootDir, 'state.lock');

      const holderScript = `
        const fs = require('node:fs');
        const lockPath = process.argv[1];
        const fd = fs.openSync(lockPath, 'wx', 0o600);
        fs.writeFileSync(fd, 'pid=' + process.pid + '\\nstart=' + Date.now() + '\\n');
        fs.fsyncSync(fd);
        process.stdout.write('LOCKED:' + process.pid + '\\n');
        setInterval(() => {}, 1000);
      `;
      const holder = ctx.sandbox.spawnTracked(process.execPath, ['-e', holderScript, lockPath]);
      await new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('Lock holder timed out')), 5000);
        holder.stdout.on('data', (chunk) => {
          if (chunk.toString('utf8').includes('LOCKED:')) {
            clearTimeout(timer);
            resolve();
          }
        });
        holder.on('exit', (code) => {
          clearTimeout(timer);
          reject(new Error(`Holder exited prematurely with ${code}`));
        });
      });

      const tryAcquireScript = `
        const fs = require('node:fs');
        const lockPath = process.argv[1];
        function isPidAlive(pid) {
          try { process.kill(pid, 0); return true; } catch { return false; }
        }
        try {
          const fd = fs.openSync(lockPath, 'wx', 0o600);
          fs.writeFileSync(fd, 'pid=' + process.pid + '\\n');
          fs.closeSync(fd);
          process.exit(0);
        } catch (err) {
          if (err.code !== 'EEXIST') process.exit(1);
          const raw = fs.readFileSync(lockPath, 'utf8');
          const m = raw.match(/pid=(\\d+)/);
          const ownerPid = m ? Number(m[1]) : 0;
          if (ownerPid > 0 && isPidAlive(ownerPid)) {
            process.stderr.write('LockConflict:409:pid=' + ownerPid);
            process.exit(40);
          }
          fs.unlinkSync(lockPath);
          const fd = fs.openSync(lockPath, 'wx', 0o600);
          fs.writeFileSync(fd, 'pid=' + process.pid + '\\nreclaimed=1\\n');
          fs.closeSync(fd);
          process.exit(0);
        }
      `;

      const contended = await ctx.sandbox.runCmd(process.execPath, ['-e', tryAcquireScript, lockPath]);
      assert.equal(contended.status, 40, `Expected non-blocking LockConflict exit 40, got ${contended.status}`);
      assert.match(contended.stderr, /LockConflict:409/);

      // Kill live holder -> simulate stale lock reclamation
      holder.kill('SIGKILL');
      await new Promise((resolve) => holder.once('exit', resolve));

      const reclaimed = await ctx.sandbox.runCmd(process.execPath, ['-e', tryAcquireScript, lockPath]);
      assert.equal(reclaimed.status, 0, `Expected stale lock reclamation exit 0, got ${reclaimed.status}: ${reclaimed.stderr}`);
      assert.match(fs.readFileSync(lockPath, 'utf8'), /reclaimed=1/);
      return 'live PID lock conflict (409) + dead PID stale reclamation verified';
    },
  },
  {
    id: 'FI-03-T1-03',
    feature: 'FI-03',
    tier: 1,
    title: 'Crash journal pending-commit.json replay to events and receipts NDJSON',
    tags: ['persistence', 'crash-recovery'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-pending');
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const corruptCases = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-corrupt-cases.json'), 'utf8'));
      const { hash } = atomicWriteState(rootDir, state, { canonical: ctx.canonical });

      const pendingCommit = {
        ...corruptCases.pendingCommit,
        afterHash: hash,
        event: {
          id: 'evt_commit_0001',
          type: 'state.saved',
          revision: state.revision,
          stateHash: hash,
        },
        receipt: {
          idempotencyKey: 'rcpt_commit_0001',
          txId: corruptCases.pendingCommit.txId,
          revision: state.revision,
          at: '2026-11-26T00:01:00Z',
        },
      };
      const pendingPath = path.join(rootDir, 'pending-commit.json');
      fs.writeFileSync(pendingPath, JSON.stringify(pendingCommit, null, 2), { mode: 0o600 });

      // Replay pending commit when state.json matches afterHash
      const currentState = JSON.parse(fs.readFileSync(path.join(rootDir, 'state.json'), 'utf8'));
      const currentHash = ctx.canonical.canonicalStateHash(currentState);
      const pending = JSON.parse(fs.readFileSync(pendingPath, 'utf8'));
      assert.equal(currentHash, pending.afterHash);

      const eventsPath = path.join(rootDir, 'events.ndjson');
      const receiptsDir = path.join(rootDir, 'handoff');
      const receiptsPath = path.join(receiptsDir, 'receipts.ndjson');
      fs.mkdirSync(receiptsDir, { recursive: true, mode: 0o700 });
      fs.appendFileSync(eventsPath, `${JSON.stringify(pending.event)}\n`, { mode: 0o600 });
      fs.appendFileSync(receiptsPath, `${JSON.stringify(pending.receipt)}\n`, { mode: 0o600 });
      fs.unlinkSync(pendingPath);

      assert.equal(fs.existsSync(pendingPath), false, 'pending-commit.json must be removed after replay');
      assert.equal(fs.readFileSync(eventsPath, 'utf8').trim().split('\n').length, 1);
      assert.equal(fs.readFileSync(receiptsPath, 'utf8').trim().split('\n').length, 1);
      return 'pending-commit.json replayed to events.ndjson + receipts.ndjson and cleaned';
    },
  },
  {
    id: 'FI-03-T1-04',
    feature: 'FI-03',
    tier: 1,
    title: 'Backup rotation retention (20 count / 14 days / 200 MiB budget)',
    tags: ['persistence', 'backups'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-backups');
      const backupsDir = path.join(rootDir, 'backups');
      fs.mkdirSync(backupsDir, { recursive: true, mode: 0o700 });

      const nowMs = Date.UTC(2026, 10, 26, 12, 0, 0);
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const payload = JSON.stringify(state);

      // Create 25 backups: 20 recent (hours apart across days 0..1) + 5 older (10, 13, 14, 15, 20 days ago)
      for (let i = 0; i < 20; i += 1) {
        const p = path.join(backupsDir, `state-recent-${String(i).padStart(2, '0')}.json`);
        fs.writeFileSync(p, payload, 'utf8');
        const ts = new Date(nowMs - i * 3_600_000);
        fs.utimesSync(p, ts, ts);
      }
      for (const daysAgo of [10, 13, 14, 15, 20]) {
        const p = path.join(backupsDir, `state-old-${daysAgo}d.json`);
        fs.writeFileSync(p, payload, 'utf8');
        const ts = new Date(nowMs - daysAgo * 86_400_000);
        fs.utimesSync(p, ts, ts);
      }

      const res = pruneBackups(backupsDir, { nowMs });
      // Newest 20 kept + 10d and 13d (inclusive 14-day window: today - 13 .. today), while 14d, 15d, 20d pruned
      assert.equal(res.kept.length, 22, `Expected 22 kept backups, got ${res.kept.length}`);
      assert.equal(res.kept.includes('state-old-10d.json'), true, '10-day-old backup must be kept');
      assert.equal(res.kept.includes('state-old-13d.json'), true, '13-day-old boundary backup (today - 13) must be kept');
      assert.deepEqual(
        res.deleted.sort(),
        ['state-old-14d.json', 'state-old-15d.json', 'state-old-20d.json'],
      );
      return `backup pruning kept=${res.kept.length} pruned=${res.deleted.length}`;
    },
  },
  {
    id: 'FI-03-T1-05',
    feature: 'FI-03',
    tier: 1,
    title: 'Corrupt state.json recovery fallback, corrupt-* quarantine, and --root isolation',
    tags: ['persistence', 'recovery', 'isolation'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-recover');
      const backupsDir = path.join(rootDir, 'backups');
      fs.mkdirSync(backupsDir, { recursive: true, mode: 0o700 });

      const base = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const corruptCases = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-corrupt-cases.json'), 'utf8'));

      // Seed recovery-checkpoint at rev 6 and backup at rev 7
      const rev6 = cloneJson(base);
      rev6.revision = 6;
      rev6.coreMeta.revision = 6;
      rev6.coreMeta.stateHash = ctx.canonical.canonicalStateHash(rev6);
      fs.writeFileSync(path.join(rootDir, 'recovery-checkpoint.json'), JSON.stringify(rev6), { mode: 0o600 });

      const rev7 = cloneJson(base);
      rev7.revision = 7;
      rev7.coreMeta.revision = 7;
      rev7.coreMeta.stateHash = ctx.canonical.canonicalStateHash(rev7);
      fs.writeFileSync(path.join(backupsDir, 'state-r7.json'), JSON.stringify(rev7), { mode: 0o600 });

      // Corrupt primary state.json
      fs.writeFileSync(path.join(rootDir, 'state.json'), corruptCases.truncatedJson, { mode: 0o600 });

      const recovered = recoverStateFromWorkspace(rootDir, { canonical: ctx.canonical, assertApi: ctx.assert });
      assert.equal(recovered.restoredRevision, 7, 'Must pick highest valid revision (7 > 6)');
      assert.ok(recovered.quarantinePath && fs.existsSync(recovered.quarantinePath));
      assert.equal(fs.readFileSync(recovered.quarantinePath, 'utf8'), corruptCases.truncatedJson);

      const finalState = JSON.parse(fs.readFileSync(path.join(rootDir, 'state.json'), 'utf8'));
      ctx.assert.stateV2Envelope(finalState, 'recovered-state');
      ctx.assert.canonicalParity(finalState, rev7.coreMeta.stateHash, 'recovered-state');

      if (ctx.mode === 'app' && ctx.appDriver.appBin) {
        const spec = await ctx.appDriver.verifyBinaryLaunchContract();
        assert.equal(spec.env.INCHWISE_ROOT, ctx.sandboxRoot);
      }
      return `quarantined corrupt file and restored rev=${recovered.restoredRevision}`;
    },
  },
];
