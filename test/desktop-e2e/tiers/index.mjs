import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export const ALL_FEATURES = Array.from({ length: 17 }, (_, i) => `FI-${String(i + 1).padStart(2, '0')}`);

export const COVERAGE_THRESHOLDS = {
  tier1PerFeature: 5,
  tier2PerFeature: 5,
  tier3Total: 20,
  tier4Total: 10,
};

export async function loadAllCases({ includeTier5 = false } = {}) {
  const cases = [];
  const tierList = includeTier5 ? [1, 2, 3, 4, 5] : [1, 2, 3, 4];
  for (const tierNum of tierList) {
    const tierDir = path.join(__dirname, `tier${tierNum}`);
    if (!fs.existsSync(tierDir)) continue;
    const files = fs.readdirSync(tierDir)
      .filter((name) => name.endsWith('.mjs'))
      .sort((a, b) => a.localeCompare(b));
    for (const file of files) {
      const fullPath = path.join(tierDir, file);
      const mod = await import(pathToFileURL(fullPath).href);
      const exported = Array.isArray(mod.cases)
        ? mod.cases
        : (Array.isArray(mod.default) ? mod.default : []);
      for (const tc of exported) {
        if (!tc || typeof tc !== 'object') {
          throw new Error(`Invalid test case entry in ${file}`);
        }
        if (!tc.id || !tc.feature || !tc.tier || !tc.title || typeof tc.run !== 'function') {
          throw new Error(`Incomplete test case metadata in ${file}: ${JSON.stringify(tc)}`);
        }
        cases.push({
          ...tc,
          tags: Array.isArray(tc.tags) ? tc.tags : [],
          sourceFile: `tier${tierNum}/${file}`,
        });
      }
    }
  }
  return cases;
}

export function filterCases(allCases, { tier = 'all', feature = null } = {}) {
  return allCases.filter((tc) => {
    if (tier !== 'all' && String(tc.tier) !== String(tier)) return false;
    if (feature && tc.feature !== feature) return false;
    return true;
  });
}

export function summarizeCaseCounts(allCases) {
  const byTier = { 1: 0, 2: 0, 3: 0, 4: 0, 5: 0 };
  const byFeature = {};
  for (const f of ALL_FEATURES) {
    byFeature[f] = { 1: 0, 2: 0, 3: 0, 4: 0, 5: 0, total: 0 };
  }
  for (const tc of allCases) {
    byTier[tc.tier] = (byTier[tc.tier] || 0) + 1;
    if (!byFeature[tc.feature]) {
      byFeature[tc.feature] = { 1: 0, 2: 0, 3: 0, 4: 0, 5: 0, total: 0 };
    }
    byFeature[tc.feature][tc.tier] = (byFeature[tc.feature][tc.tier] || 0) + 1;
    byFeature[tc.feature].total += 1;
  }
  return { total: allCases.length, byTier, byFeature };
}

export function validateCoverageThresholds(counts, { feature = null } = {}) {
  const violations = [];
  const targetFeatures = feature ? [feature] : ALL_FEATURES;

  for (const f of targetFeatures) {
    const fc = counts.byFeature[f] || { 1: 0, 2: 0 };
    if ((fc[1] || 0) < COVERAGE_THRESHOLDS.tier1PerFeature) {
      violations.push(`${f} Tier 1 count ${fc[1] || 0} < ${COVERAGE_THRESHOLDS.tier1PerFeature}`);
    }
    if ((fc[2] || 0) < COVERAGE_THRESHOLDS.tier2PerFeature) {
      violations.push(`${f} Tier 2 count ${fc[2] || 0} < ${COVERAGE_THRESHOLDS.tier2PerFeature}`);
    }
  }

  if (!feature) {
    if ((counts.byTier[3] || 0) < COVERAGE_THRESHOLDS.tier3Total) {
      violations.push(`Tier 3 total ${counts.byTier[3] || 0} < ${COVERAGE_THRESHOLDS.tier3Total}`);
    }
    if ((counts.byTier[4] || 0) < COVERAGE_THRESHOLDS.tier4Total) {
      violations.push(`Tier 4 total ${counts.byTier[4] || 0} < ${COVERAGE_THRESHOLDS.tier4Total}`);
    }
  }

  return {
    ok: violations.length === 0,
    violations,
  };
}
