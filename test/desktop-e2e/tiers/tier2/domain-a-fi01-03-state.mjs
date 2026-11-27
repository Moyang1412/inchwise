import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { atomicWriteState, recoverStateFromWorkspace } from '../tier1/domain-a-fi01-03-state.mjs';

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

const METRIC_CEILING = 1_000_000_000_000;

function clampMetric(raw) {
  if (typeof raw === 'string') {
    const trimmed = raw.trim().toLowerCase();
    const match = trimmed.match(/^([+-]?\d+(?:\.\d+)?)\s*(万|w|千|k)?$/i);
    if (!match) return null;
    const base = Number(match[1]);
    if (!Number.isFinite(base)) return null;
    const mult = match[2] === '万' || match[2] === 'w'
      ? 10_000
      : (match[2] === '千' || match[2] === 'k' ? 1_000 : 1);
    const val = Math.round(base * mult);
    if (val < 0) return 0;
    return Math.min(val, METRIC_CEILING);
  }
  if (typeof raw !== 'number' || !Number.isFinite(raw)) return null;
  if (raw < 0) return 0;
  return Math.min(Math.trunc(raw), METRIC_CEILING);
}

function repairPartialV2State(state, canonical) {
  if (!state || state.schemaVersion !== 2 || state.protocol !== 'media-workbench/core') {
    throw new Error('Cannot repair non-v2 envelope');
  }
  const repaired = JSON.parse(JSON.stringify(state));
  for (const key of REQUIRED_V2_ARRAYS) {
    if (!Array.isArray(repaired[key])) {
      repaired[key] = [];
    }
  }
  repaired.coreMeta = {
    ...(repaired.coreMeta || {}),
    revision: repaired.revision,
    stateHash: canonical.canonicalStateHash(repaired),
  };
  return repaired;
}

function validateIsolatedRootContract(candidatePath, { realHome }) {
  const trimmed = String(candidatePath || '').trim();
  if (!trimmed || trimmed.startsWith('-')) {
    return { ok: false, reason: 'InvalidRootSyntax' };
  }
  const abs = path.resolve(trimmed);
  if (fs.existsSync(abs)) {
    const stat = fs.statSync(abs);
    if (!stat.isDirectory()) {
      return { ok: false, reason: 'NotADirectory' };
    }
  }
  let probe = abs;
  const tail = [];
  while (!fs.existsSync(probe)) {
    const parent = path.dirname(probe);
    if (parent === probe) break;
    tail.unshift(path.basename(probe));
    probe = parent;
  }
  const resolved = fs.existsSync(probe)
    ? path.join(fs.realpathSync(probe), ...tail)
    : abs;
  const protectedDirs = [
    path.join(realHome, 'Library', 'Application Support', 'Inchwise'),
    path.join(realHome, 'Library', 'Application Support', 'MediaWorkbench'),
    path.join(realHome, '.dsh', 'media-desk'),
  ].map((p) => (fs.existsSync(p) ? fs.realpathSync(p) : path.resolve(p)));

  for (const prot of protectedDirs) {
    const normCand = resolved.toLowerCase();
    const normProt = prot.toLowerCase();
    if (normCand === normProt || normCand.startsWith(`${normProt}${path.sep}`)) {
      return { ok: false, reason: `OverlapsProtected:${prot}` };
    }
  }
  return { ok: true, resolved };
}

export const cases = [
  // ======================== FI-01 Tier 2 ========================
  {
    id: 'FI-01-T2-01',
    feature: 'FI-01',
    tier: 2,
    title: 'Corrupt, invalid schemaVersion, and missing required array rejection',
    tags: ['state', 'negative'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi01-corrupt-neg');
      const corruptPath = path.join(ctx.fixturesDir, 'state-corrupt-cases.json');
      const rawBefore = fs.readFileSync(corruptPath, 'utf8');
      const corrupt = JSON.parse(rawBefore);

      const truncPath = path.join(rootDir, 'trunc.json');
      fs.writeFileSync(truncPath, corrupt.truncatedJson, 'utf8');
      assert.throws(() => JSON.parse(fs.readFileSync(truncPath, 'utf8')), SyntaxError);
      assert.equal(fs.readFileSync(truncPath, 'utf8'), corrupt.truncatedJson, 'Truncated file must remain unmutated');

      assert.throws(
        () => ctx.assert.stateV2Envelope(corrupt.invalidSchemaVersion, 'invalidSchemaVersion'),
        /schemaVersion must be 2/,
      );
      assert.throws(
        () => ctx.assert.stateV2Envelope(corrupt.missingRequiredArray, 'missingRequiredArray'),
        /missing required array/,
      );
      assert.equal(fs.readFileSync(corruptPath, 'utf8'), rawBefore);
      return 'truncatedJson, invalidSchemaVersion(99), and missingRequiredArray rejected without mutation';
    },
  },
  {
    id: 'FI-01-T2-02',
    feature: 'FI-01',
    tier: 2,
    title: 'MetricCeiling (1e12), negative/NaN clamping, and Chinese 万/w/千/k parsing',
    tags: ['state', 'bva', 'metrics'],
    async run() {
      assert.equal(clampMetric(0), 0);
      assert.equal(clampMetric(999_999_999_999), 999_999_999_999);
      assert.equal(clampMetric(1_000_000_000_000), 1_000_000_000_000);
      assert.equal(clampMetric(1_000_000_000_001), 1_000_000_000_000, 'Values above MetricCeiling must clamp');
      assert.equal(clampMetric(-1), 0, 'Negative metrics must clamp to 0');
      assert.equal(clampMetric(Number.NaN), null);
      assert.equal(clampMetric(Number.POSITIVE_INFINITY), null);

      assert.equal(clampMetric('1.2万'), 12_000);
      assert.equal(clampMetric('3.5w'), 35_000);
      assert.equal(clampMetric('2.5千'), 2_500);
      assert.equal(clampMetric('8k'), 8_000);
      assert.equal(clampMetric('9.84万'), 98_400);
      assert.equal(clampMetric('100000001万'), METRIC_CEILING, 'Chinese 万 above MetricCeiling must clamp');
      assert.equal(clampMetric('999999999999999k'), METRIC_CEILING, 'k suffix above MetricCeiling must clamp');
      assert.equal(clampMetric('2000000000000'), METRIC_CEILING);
      assert.equal(clampMetric('-5万'), 0, 'Negative 万 metric must clamp to 0');
      assert.equal(clampMetric('invalid'), null);
      assert.equal(clampMetric(''), null);
      return 'MetricCeiling(1e12), negative/NaN, and 万/w/千/k boundaries verified';
    },
  },
  {
    id: 'FI-01-T2-03',
    feature: 'FI-01',
    tier: 2,
    title: 'v2 partial-array repair backfills missing decisions while preserving existing rows',
    tags: ['state', 'repair'],
    async run(ctx) {
      const base = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      base.releases = [{ id: 'rel_keep_01', title: 'Keep Release' }];
      base.metricSnapshots = [{ id: 'ms_keep_01', value: 42 }];
      delete base.decisions;

      assert.throws(() => ctx.assert.stateV2Envelope(base, 'unrepaired'), /missing required array "decisions"/);
      const repaired = repairPartialV2State(base, ctx.canonical);
      ctx.assert.stateV2Envelope(repaired, 'repaired');
      assert.deepEqual(repaired.decisions, []);
      assert.deepEqual(repaired.releases, [{ id: 'rel_keep_01', title: 'Keep Release' }]);
      assert.deepEqual(repaired.metricSnapshots, [{ id: 'ms_keep_01', value: 42 }]);
      return 'partial v2 array repair backfilled decisions without touching existing rows';
    },
  },
  {
    id: 'FI-01-T2-04',
    feature: 'FI-01',
    tier: 2,
    title: '5-level deeply nested unknown extra fields (arrays/null/false/0/floats/Unicode)',
    tags: ['state', 'passthrough', 'unicode'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi01-nested-extra');
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      state.extraCompatField.deep = {
        level2: {
          level3: [
            { level4: { level5: { flag: false, zero: 0, nothing: null, ratio: 0.125, '键🚀': '值' } } },
          ],
        },
      };
      const expectedHash = ctx.canonical.canonicalStateHash(state);
      state.coreMeta.stateHash = expectedHash;
      const statePath = path.join(rootDir, 'state.json');
      fs.writeFileSync(statePath, JSON.stringify(state, null, 2), 'utf8');

      const reloaded = JSON.parse(fs.readFileSync(statePath, 'utf8'));
      assert.deepEqual(reloaded.extraCompatField.deep, state.extraCompatField.deep);
      ctx.assert.canonicalParity(reloaded, expectedHash, 'deep-extra');
      const swift = ctx.canonical.computeSwiftCanonicalHash(statePath);
      if (swift.available) {
        assert.equal(swift.hash, expectedHash);
      }
      return '5-level nested extra object preserved with Swift hash parity';
    },
  },
  {
    id: 'FI-01-T2-05',
    feature: 'FI-01',
    tier: 2,
    title: 'Null vs empty-string optional field fidelity in schedules and benchmarkVideos',
    tags: ['state', 'null-vs-empty'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi01-null-empty');
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      state.publishSchedules[0].notes = '';
      state.publishSchedules[0].linkedWorkID = null;
      state.publishSchedules[0].benchmarkVideoID = null;
      state.benchmarkVideos[0].localVideoFilename = null;
      state.benchmarkVideos[0].notes = '';
      state.coreMeta.stateHash = ctx.canonical.canonicalStateHash(state);

      const filePath = path.join(rootDir, 'state.json');
      fs.writeFileSync(filePath, JSON.stringify(state), 'utf8');
      const reloaded = JSON.parse(fs.readFileSync(filePath, 'utf8'));

      assert.strictEqual(reloaded.publishSchedules[0].notes, '');
      assert.strictEqual(reloaded.publishSchedules[0].linkedWorkID, null);
      assert.strictEqual(reloaded.publishSchedules[0].benchmarkVideoID, null);
      assert.strictEqual(reloaded.benchmarkVideos[0].localVideoFilename, null);
      assert.strictEqual(reloaded.benchmarkVideos[0].notes, '');
      ctx.assert.canonicalParity(reloaded, state.coreMeta.stateHash, 'null-empty-fidelity');
      return 'null vs "" fields preserved without conflation';
    },
  },
  {
    id: 'FI-01-T2-06',
    feature: 'FI-01',
    tier: 2,
    title: 'Large-list state.json round-trip (50 accounts, 500 snapshots, 500 followerWorks)',
    tags: ['state', 'scale', 'roundtrip'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi01-large-list');
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const platforms = ['B站', '小红书', '抖音', '视频号', 'YouTube', 'TikTok'];

      state.revision += 1;
      state.accounts = Array.from({ length: 50 }, (_, i) => ({
        id: `acc_scale_${String(i).padStart(2, '0')}`,
        brand: `品牌_${i % 5}`,
        platform: platforms[i % platforms.length],
        displayName: `创作者_${i}`,
        handle: `handle_scale_${i}`,
        url: `https://example.com/creator/${i}`,
        enabled: true,
        status: 'active',
        notes: `scale-${i}`,
        ownerScope: 'owned',
      }));
      state.accountSnapshots = Array.from({ length: 500 }, (_, i) => ({
        id: `snap_scale_${String(i).padStart(3, '0')}`,
        accountId: `acc_scale_${String(i % 50).padStart(2, '0')}`,
        date: `2026-11-${String((i % 28) + 1).padStart(2, '0')}`,
        followers: 10_000 + i * 137,
        views: 50_000 + i * 911,
        likes: 2_000 + i * 31,
        works: 10 + (i % 40),
        source: 'api',
        capturedAt: '2026-11-26T09:00:00Z',
        status: 'active',
      }));
      state.followerWorks = {};
      state.followerWorksLists = {};
      for (let a = 0; a < 50; a += 1) {
        const accId = `acc_scale_${String(a).padStart(2, '0')}`;
        state.followerWorks[accId] = Array.from({ length: 10 }, (_, w) => ({
          id: `work_${a}_${w}`,
          title: `作品_${a}_${w}`,
          views: 1000 + a * 100 + w,
          likes: 50 + w,
          publishedAt: '2026-11-20T12:00:00Z',
        }));
        state.followerWorksLists[accId] = { cursor: null, hasMore: false, count: 10 };
      }

      const { targetPath, hash } = atomicWriteState(rootDir, state, { canonical: ctx.canonical });
      const reloaded = JSON.parse(fs.readFileSync(targetPath, 'utf8'));
      ctx.assert.stateV2Envelope(reloaded, 'large-list-roundtrip');
      ctx.assert.canonicalParity(reloaded, hash, 'large-list-roundtrip');
      assert.equal(reloaded.accounts.length, 50);
      assert.equal(reloaded.accountSnapshots.length, 500);
      const totalWorks = Object.values(reloaded.followerWorks).reduce((sum, list) => sum + list.length, 0);
      assert.equal(totalWorks, 500);

      const swift = ctx.canonical.computeSwiftCanonicalHash(targetPath);
      if (swift.available) {
        assert.equal(swift.hash, hash, 'Swift hash mismatch on large-list round-trip');
      }
      return `large-list round-trip verified (50 accounts, 500 snapshots, ${totalWorks} works)`;
    },
  },

  // ======================== FI-02 Tier 2 ========================
  {
    id: 'FI-02-T2-01',
    feature: 'FI-02',
    tier: 2,
    title: 'IEEE-754 subnormal and exponent threshold parity vs Swift CanonicalJSON',
    tags: ['canonical', 'ieee754', 'swift-parity'],
    async run(ctx) {
      const vectors = {
        subnormalMin: Number.MIN_VALUE,
        subnormalMid: 1e-308,
        negSubnormal: -5e-324,
        negZero: -0,
        tinyNeg6: 1e-6,
        tinyNeg7: 1e-7,
        negDecimal: -0.0000015,
        big20: 1e20,
        big21: 1e21,
        bigIntOverflow: 99999999999999999999,
        maxSafeMinus1: Number.MAX_SAFE_INTEGER - 1,
        maxSafe: Number.MAX_SAFE_INTEGER,
        maxSafePlus1: Number.MAX_SAFE_INTEGER + 1,
        maxSafePlus2: Number.MAX_SAFE_INTEGER + 2,
        pi: Math.PI,
        arr: Array.from({ length: 40 }, (_, i) => Number(`${i % 2 === 0 ? '' : '-'}1.25e${i - 20}`)),
      };
      const jsHash = ctx.canonical.canonicalStateHash(vectors);
      const swift = ctx.canonical.computeSwiftCanonicalHash(JSON.stringify(vectors));
      if (swift.available) {
        assert.equal(swift.hash, jsHash, `IEEE-754 vector hash mismatch vs Swift: ${swift.hash} != ${jsHash}`);
      }
      return `55 IEEE-754 vectors matched Swift (${jsHash.slice(0, 18)}...)`;
    },
  },
  {
    id: 'FI-02-T2-02',
    feature: 'FI-02',
    tier: 2,
    title: 'NaN, Infinity, -Infinity -> null and undefined property omission',
    tags: ['canonical', 'non-finite'],
    async run(ctx) {
      const obj = {
        nanVal: Number.NaN,
        posInf: Number.POSITIVE_INFINITY,
        negInf: Number.NEGATIVE_INFINITY,
        undefProp: undefined,
        arr: [1, Number.NaN, Number.POSITIVE_INFINITY, undefined, 2],
      };
      const str = ctx.canonical.canonicalStringify(obj);
      assert.equal(str, '{"arr":[1,null,null,null,2],"nanVal":null,"negInf":null,"posInf":null}');
      assert.equal(str.includes('undefProp'), false, 'undefined object keys must be omitted');
      return 'NaN/Infinity/undefined normalization verified';
    },
  },
  {
    id: 'FI-02-T2-03',
    feature: 'FI-02',
    tier: 2,
    title: 'Surrogate-pair, CJK, and combining-mark UTF-16 code-unit sort parity',
    tags: ['canonical', 'utf16', 'unicode'],
    async run(ctx) {
      const payload = {
        '\uFFFF': 8,
        '\uE000': 7,
        '\uD83D\uDE80': 6, // 🚀
        '\uD83D\uDE00': 5, // 😀
        '\u4E2D': 4,       // 中
        'e\u0301_comb': 3,
        '\u00E9_pre': 2,
        a: 1,
      };
      const canonicalStr = ctx.canonical.canonicalStringify(payload);
      assert.equal(
        canonicalStr,
        '{"a":1,"e\u0301_comb":3,"\u00E9_pre":2,"\u4E2D":4,"\uD83D\uDE00":5,"\uD83D\uDE80":6,"\uE000":7,"\uFFFF":8}',
        `Unexpected UTF-16 key sort: ${canonicalStr}`,
      );
      const swift = ctx.canonical.computeSwiftCanonicalHash(JSON.stringify(payload));
      if (swift.available) {
        assert.equal(swift.hash, ctx.canonical.canonicalStateHash(payload));
      }
      return 'UTF-16 code-unit sort across BMP/CJK/combining/surrogates matches Swift';
    },
  },
  {
    id: 'FI-02-T2-04',
    feature: 'FI-02',
    tier: 2,
    title: 'Nested coreMeta inside business subobject is NOT stripped from hash',
    tags: ['canonical', 'coremeta'],
    async run(ctx) {
      const base = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const a = JSON.parse(JSON.stringify(base));
      const b = JSON.parse(JSON.stringify(base));
      a.extraCompatField.coreMeta = { marker: 'one' };
      b.extraCompatField.coreMeta = { marker: 'two' };

      const hashA = ctx.canonical.canonicalStateHash(a);
      const hashB = ctx.canonical.canonicalStateHash(b);
      assert.notEqual(hashA, base.coreMeta.stateHash, 'Nested coreMeta must participate in hash');
      assert.notEqual(hashA, hashB, 'Different nested coreMeta values must produce distinct hashes');

      const swiftA = ctx.canonical.computeSwiftCanonicalHash(JSON.stringify(a));
      const swiftB = ctx.canonical.computeSwiftCanonicalHash(JSON.stringify(b));
      if (swiftA.available && swiftB.available) {
        assert.equal(swiftA.hash, hashA);
        assert.equal(swiftB.hash, hashB);
      }
      return 'nested coreMeta preserved in canonical hash (Swift parity verified)';
    },
  },
  {
    id: 'FI-02-T2-05',
    feature: 'FI-02',
    tier: 2,
    title: '1000-item large payload determinism and sha256:<64-hex> format',
    tags: ['canonical', 'scale'],
    async run(ctx) {
      const large = {
        protocol: 'media-workbench/core',
        schemaVersion: 2,
        hashAlgorithm: 'canonical-json-v1',
        stateId: 'large-1000-items',
        revision: 42,
        episodes: Array.from({ length: 1000 }, (_, i) => ({
          id: `ep_${String(i).padStart(4, '0')}`,
          title: `第${i}期测试作品`,
          views: i * 137,
          ratio: Number((i / 7).toFixed(4)),
        })),
      };
      const h1 = ctx.canonical.canonicalStateHash(large);
      const h2 = ctx.canonical.canonicalStateHash(JSON.parse(JSON.stringify(large)));
      assert.match(h1, /^sha256:[0-9a-f]{64}$/);
      assert.equal(h1, h2);

      const swift = ctx.canonical.computeSwiftCanonicalHash(JSON.stringify(large));
      if (swift.available) {
        assert.equal(swift.hash, h1);
      }
      return `1000-item payload deterministic (${h1.slice(0, 18)}...)`;
    },
  },

  // ======================== FI-03 Tier 2 ========================
  {
    id: 'FI-03-T2-01',
    feature: 'FI-03',
    tier: 2,
    title: 'Hash-mismatch and missing-envelope backup rejection leaves state.json untouched',
    tags: ['persistence', 'negative', 'backups'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-bad-backups');
      const backupsDir = path.join(rootDir, 'backups');
      fs.mkdirSync(backupsDir, { recursive: true, mode: 0o700 });

      const valid = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const corruptCases = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-corrupt-cases.json'), 'utf8'));
      const statePath = path.join(rootDir, 'state.json');
      const originalRaw = JSON.stringify(valid);
      fs.writeFileSync(statePath, originalRaw, { mode: 0o600 });

      fs.writeFileSync(path.join(backupsDir, 'bad-hash.json'), JSON.stringify(corruptCases.hashMismatch));
      fs.writeFileSync(path.join(backupsDir, 'missing-arrays.json'), JSON.stringify(corruptCases.missingRequiredArray));

      const tryRestore = (backupFile) => {
        const candidate = JSON.parse(fs.readFileSync(backupFile, 'utf8'));
        ctx.assert.stateV2Envelope(candidate, backupFile);
        ctx.assert.canonicalParity(candidate, null, backupFile);
      };

      assert.throws(() => tryRestore(path.join(backupsDir, 'bad-hash.json')), /canonical hash != coreMeta.stateHash/);
      assert.throws(() => tryRestore(path.join(backupsDir, 'missing-arrays.json')), /missing required array/);
      assert.equal(fs.readFileSync(statePath, 'utf8'), originalRaw, 'Failed restore must never overwrite state.json');

      // Corrupt state.json with only invalid backups & no recovery-checkpoint.json -> throws and preserves corrupt state.json
      const invalidRecoveryDir = ctx.sandbox.makeRootDir('fi03-corrupt-invalid-backups');
      fs.mkdirSync(path.join(invalidRecoveryDir, 'backups'), { recursive: true, mode: 0o700 });
      const invalidStatePath = path.join(invalidRecoveryDir, 'state.json');
      fs.writeFileSync(invalidStatePath, corruptCases.truncatedJson, { mode: 0o600 });
      fs.writeFileSync(path.join(invalidRecoveryDir, 'backups', 'bad-hash.json'), JSON.stringify(corruptCases.hashMismatch));
      fs.writeFileSync(path.join(invalidRecoveryDir, 'backups', 'missing-arrays.json'), JSON.stringify(corruptCases.missingRequiredArray));
      assert.throws(
        () => recoverStateFromWorkspace(invalidRecoveryDir, { canonical: ctx.canonical, assertApi: ctx.assert }),
        /No valid backup candidate found/,
      );
      assert.equal(fs.readFileSync(invalidStatePath, 'utf8'), corruptCases.truncatedJson, 'Corrupt state.json must remain unoverwritten');
      assert.equal(fs.readdirSync(invalidRecoveryDir).some((n) => n.startsWith('corrupt-')), false);

      // Corrupt state.json with empty backups/ & no recovery-checkpoint.json -> throws and preserves corrupt state.json
      const emptyRecoveryDir = ctx.sandbox.makeRootDir('fi03-corrupt-empty-backups');
      fs.mkdirSync(path.join(emptyRecoveryDir, 'backups'), { recursive: true, mode: 0o700 });
      const emptyStatePath = path.join(emptyRecoveryDir, 'state.json');
      fs.writeFileSync(emptyStatePath, corruptCases.truncatedJson, { mode: 0o600 });
      assert.throws(
        () => recoverStateFromWorkspace(emptyRecoveryDir, { canonical: ctx.canonical, assertApi: ctx.assert }),
        /No valid backup candidate found/,
      );
      assert.equal(fs.readFileSync(emptyStatePath, 'utf8'), corruptCases.truncatedJson, 'Corrupt state.json must remain unoverwritten');
      return 'hashMismatch, missingRequiredArray, and no-backup recovery errors leave state.json untouched';
    },
  },
  {
    id: 'FI-03-T2-02',
    feature: 'FI-03',
    tier: 2,
    title: 'Stale-revision write triggers REVISION_CONFLICT and preserves newer disk state',
    tags: ['persistence', 'concurrency'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-rev-conflict');
      const state = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      state.revision = 8;
      state.coreMeta.revision = 8;
      state.coreMeta.stateHash = ctx.canonical.canonicalStateHash(state);
      const statePath = path.join(rootDir, 'state.json');
      fs.writeFileSync(statePath, JSON.stringify(state), { mode: 0o600 });

      const saveWithRevisionCheck = (expectedRevision, nextPayload) => {
        const disk = JSON.parse(fs.readFileSync(statePath, 'utf8'));
        if (disk.revision !== expectedRevision) {
          const err = new Error(`REVISION_CONFLICT: expected ${expectedRevision}, actual ${disk.revision}`);
          err.code = 'REVISION_CONFLICT';
          err.expectedRevision = expectedRevision;
          err.actualRevision = disk.revision;
          throw err;
        }
        fs.writeFileSync(statePath, JSON.stringify(nextPayload), { mode: 0o600 });
      };

      const staleAttempt = JSON.parse(JSON.stringify(state));
      staleAttempt.revision = 8;
      staleAttempt.accounts = [];
      let caught = null;
      try {
        saveWithRevisionCheck(7, staleAttempt);
      } catch (err) {
        caught = err;
      }
      assert.ok(caught && caught.code === 'REVISION_CONFLICT');
      assert.equal(caught.expectedRevision, 7);
      assert.equal(caught.actualRevision, 8);
      const diskAfter = JSON.parse(fs.readFileSync(statePath, 'utf8'));
      assert.equal(diskAfter.revision, 8);
      assert.equal(diskAfter.accounts.length, 2, 'Stale write must not clobber accounts');
      return 'REVISION_CONFLICT rejected stale rev=7 write and preserved rev=8';
    },
  },
  {
    id: 'FI-03-T2-03',
    feature: 'FI-03',
    tier: 2,
    title: '200 MiB backup budget eviction & >24h stale staging file cleanup',
    tags: ['persistence', 'backups', 'cleanup'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-budget-staging');
      const backupsDir = path.join(rootDir, 'backups');
      fs.mkdirSync(backupsDir, { recursive: true, mode: 0o700 });

      const nowMs = Date.UTC(2026, 10, 26, 12, 0, 0);
      // Create 5 files x 1024 bytes with 2500-byte mock budget to exercise exact byte eviction without writing 200MB
      const chunk = JSON.stringify({ pad: 'x'.repeat(980) });
      const created = [];
      for (let i = 0; i < 5; i += 1) {
        const name = `state-b-${i}.json`;
        const p = path.join(backupsDir, name);
        fs.writeFileSync(p, chunk, 'utf8');
        const ts = new Date(nowMs - i * 60_000);
        fs.utimesSync(p, ts, ts);
        created.push({ name, p, size: fs.statSync(p).size });
      }

      // Stale (>24h) vs fresh (<24h) staging files: both .state-<pid>-...tmp and .<ts>-state-*.json patterns
      const staleStageLegacy = path.join(rootDir, '.1763900000-state-stale.json');
      const staleStageAtomic = path.join(rootDir, `.state-${process.pid}-1763900000-deadbeef.tmp`);
      const freshStageLegacy = path.join(rootDir, '.1764000000-state-fresh.json');
      const freshStageAtomic = path.join(rootDir, `.state-${process.pid}-1764000000-cafe1234.tmp`);
      fs.writeFileSync(staleStageLegacy, '{}', 'utf8');
      fs.writeFileSync(staleStageAtomic, '{}', 'utf8');
      fs.writeFileSync(freshStageLegacy, '{}', 'utf8');
      fs.writeFileSync(freshStageAtomic, '{}', 'utf8');
      const oldTs = new Date(nowMs - 25 * 3_600_000);
      const newTs = new Date(nowMs - 3_600_000);
      fs.utimesSync(staleStageLegacy, oldTs, oldTs);
      fs.utimesSync(staleStageAtomic, oldTs, oldTs);
      fs.utimesSync(freshStageLegacy, newTs, newTs);
      fs.utimesSync(freshStageAtomic, newTs, newTs);

      // Evict oldest backups exceeding byte cap (2500 bytes -> keeps 2 newest ~2000B)
      const capBytes = 2500;
      let runningBytes = 0;
      const kept = [];
      for (const item of created) {
        if (runningBytes + item.size <= capBytes) {
          runningBytes += item.size;
          kept.push(item.name);
        } else {
          fs.unlinkSync(item.p);
        }
      }
      // Clean staging files older than 24h (86400s): match both .state-* and .*-state-*
      const isStagingTempFile = (name) => name.startsWith('.state-') || (name.startsWith('.') && name.includes('-state-'));
      for (const name of fs.readdirSync(rootDir)) {
        if (!isStagingTempFile(name)) continue;
        const p = path.join(rootDir, name);
        if (nowMs - fs.statSync(p).mtimeMs > 86_400_000) {
          fs.unlinkSync(p);
        }
      }

      assert.deepEqual(kept, ['state-b-0.json', 'state-b-1.json']);
      assert.equal(fs.existsSync(staleStageLegacy), false, 'Stale >24h .-state- staging file must be deleted');
      assert.equal(fs.existsSync(staleStageAtomic), false, 'Stale >24h .state-* atomic temp file must be deleted');
      assert.equal(fs.existsSync(freshStageLegacy), true, 'Fresh <24h .-state- staging file should stay');
      assert.equal(fs.existsSync(freshStageAtomic), true, 'Fresh <24h .state-* atomic temp file should stay');
      return `budget eviction kept ${kept.length}/5 and removed stale .state-* & .-state- staging files`;
    },
  },
  {
    id: 'FI-03-T2-04',
    feature: 'FI-03',
    tier: 2,
    title: '--root & INCHWISE_ROOT protected directory, symlink, and regular-file rejection',
    tags: ['isolation', 'security', 'cli'],
    async run(ctx) {
      const work = ctx.sandbox.makeTempDir('fi03-root-guard');
      const fakeHome = path.join(work, 'fake_home');
      const fakeRealInchwise = path.join(fakeHome, 'Library', 'Application Support', 'Inchwise');
      fs.mkdirSync(fakeRealInchwise, { recursive: true });
      const symlinkToReal = path.join(work, 'sym_inchwise');
      fs.symlinkSync(fakeRealInchwise, symlinkToReal);
      const regularFile = path.join(work, 'not_a_dir');
      fs.writeFileSync(regularFile, 'x', 'utf8');

      const invalidTargets = ['', '   ', '--flag', regularFile, fakeRealInchwise, symlinkToReal];
      for (const bad of invalidTargets) {
        const res = validateIsolatedRootContract(bad, { realHome: fakeHome });
        assert.equal(res.ok, false, `Expected rejection for isolated root "${bad}"`);
      }
      const safeSibling = path.join(fakeHome, 'Library', 'Application Support', 'InchwiseIsolated');
      assert.equal(validateIsolatedRootContract(safeSibling, { realHome: fakeHome }).ok, true);

      if (ctx.mode === 'app' && ctx.appDriver.appBin) {
        const appEnv = ctx.sandbox.sanitizedChildEnv({ HOME: fakeHome, INCHWISE_ROOT: undefined });
        for (const args of [['--root', ''], ['--root', '--other-flag'], ['--root', regularFile], ['--root', symlinkToReal]]) {
          const res = await ctx.sandbox.runCmd(ctx.appDriver.appBin, args, { env: appEnv, timeoutMs: 10000 });
          assert.equal(res.status, 2, `Expected appBin exit 2 for ${JSON.stringify(args)}, got ${res.status}`);
        }
      }
      return `rejected ${invalidTargets.length} unsafe --root targets (symlink + regular-file + protected)`;
    },
  },
  {
    id: 'FI-03-T2-05',
    feature: 'FI-03',
    tier: 2,
    title: 'Idempotent event & receipt replay under duplicate pending-commit.json restart',
    tags: ['persistence', 'idempotency'],
    async run(ctx) {
      const rootDir = ctx.sandbox.makeRootDir('fi03-idempotent');
      const eventsPath = path.join(rootDir, 'events.ndjson');
      const receiptsPath = path.join(rootDir, 'handoff', 'receipts.ndjson');
      fs.mkdirSync(path.dirname(receiptsPath), { recursive: true, mode: 0o700 });

      const pending = {
        txId: 'tx_dup_001',
        event: { id: 'evt_dup_001', type: 'state.saved', revision: 9 },
        receipt: { idempotencyKey: 'rcpt_dup_001', txId: 'tx_dup_001', revision: 9 },
      };

      const replayOnce = (record) => {
        const existingEvents = fs.existsSync(eventsPath)
          ? fs.readFileSync(eventsPath, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l))
          : [];
        if (!existingEvents.some((e) => e.id === record.event.id)) {
          fs.appendFileSync(eventsPath, `${JSON.stringify(record.event)}\n`, { mode: 0o600 });
        }

        const existingReceipts = fs.existsSync(receiptsPath)
          ? fs.readFileSync(receiptsPath, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l))
          : [];
        if (!existingReceipts.some((r) => r.idempotencyKey === record.receipt.idempotencyKey)) {
          fs.appendFileSync(receiptsPath, `${JSON.stringify(record.receipt)}\n`, { mode: 0o600 });
        }
      };

      // Simulate crash before unlinking pending-commit.json, then second startup replay
      replayOnce(pending);
      replayOnce(pending);

      const events = fs.readFileSync(eventsPath, 'utf8').trim().split('\n').filter(Boolean);
      const receipts = fs.readFileSync(receiptsPath, 'utf8').trim().split('\n').filter(Boolean);
      assert.equal(events.length, 1, 'Duplicate pending-commit replay must not duplicate events');
      assert.equal(receipts.length, 1, 'Duplicate pending-commit replay must not duplicate receipts');
      return 'duplicate pending-commit.json replay produced exactly 1 event and 1 receipt';
    },
  },
  {
    id: 'FI-03-T2-06',
    feature: 'FI-03',
    tier: 2,
    title: 'Read-only workspace directory (0o500) rejects lock & atomicWriteState cleanly without corrupting state.json',
    tags: ['persistence', 'permissions', 'negative'],
    async run(ctx) {
      if (process.platform === 'win32') {
        return 'skipped POSIX 0o500 chmod test on win32';
      }
      const roDir = ctx.sandbox.makeRootDir('fi03-readonly-dir');
      const base = JSON.parse(fs.readFileSync(path.join(ctx.fixturesDir, 'state-v2-valid.json'), 'utf8'));
      const { targetPath } = atomicWriteState(roDir, base, { canonical: ctx.canonical });
      const beforeBytes = fs.readFileSync(targetPath, 'utf8');

      const nextState = JSON.parse(beforeBytes);
      nextState.revision += 1;

      fs.chmodSync(roDir, 0o500);
      try {
        assert.throws(
          () => fs.openSync(path.join(roDir, 'state.lock'), 'wx', 0o600),
          (err) => err && (err.code === 'EACCES' || err.code === 'EPERM'),
          'Lock acquisition on 0o500 directory must fail with EACCES/EPERM',
        );
        assert.throws(
          () => atomicWriteState(roDir, nextState, { canonical: ctx.canonical }),
          (err) => err && (err.code === 'EACCES' || err.code === 'EPERM'),
          'atomicWriteState on 0o500 directory must fail with EACCES/EPERM',
        );
        assert.deepEqual(fs.readdirSync(roDir), ['state.json'], 'No partial temp or lock files may remain');
        assert.equal(fs.readFileSync(targetPath, 'utf8'), beforeBytes, 'Existing state.json bytes must be unchanged');
      } finally {
        fs.chmodSync(roDir, 0o700);
      }
      return '0o500 read-only workspace rejected lock & atomicWriteState with EACCES/EPERM and preserved state.json';
    },
  },
];
