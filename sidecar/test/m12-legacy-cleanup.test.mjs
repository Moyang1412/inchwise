import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { SIDECAR_ROOT, loadConfig, resolveProfileDir, resolveProfileLocation } from '../src/config.mjs';

test('repo sidecar/config.json is cleaned of CutLoom legacy names and includes tiktok batch', (t) => {
  const cfgPath = path.join(SIDECAR_ROOT, 'config.json');
  if (!fs.existsSync(cfgPath)) {
    t.skip('repo sidecar/config.json not present');
    return;
  }
  const raw = fs.readFileSync(cfgPath, 'utf8');
  const parsed = JSON.parse(raw);

  assert.equal(parsed.web?.name, '积微');
  assert.notEqual(parsed.web?.name, 'CutLoom');
  assert.equal(raw.includes('CutLoom'), false, 'sidecar/config.json must not contain CutLoom');
  assert.equal(raw.includes('CutLoomSidecar'), false, 'sidecar/config.json must not contain CutLoomSidecar');

  assert.equal(
    parsed.profiles?.['墨点实验室']?.userDataDir,
    '~/Library/Application Support/Inchwise/sidecar/profiles/modian'
  );
  assert.equal(
    parsed.profiles?.['莫扬Moyang']?.userDataDir,
    '~/Library/Application Support/Inchwise/sidecar/profiles/moyang'
  );
  assert.ok(Array.isArray(parsed.batches), 'batches must be an array');
  assert.ok(parsed.batches.flat().includes('tiktok'), 'batches must include tiktok');
  assert.ok(parsed.web?.widgetToken && parsed.web.widgetToken.length >= 24, 'widgetToken must be preserved');
});

test('clean Inchwise profile paths still fall back to CutLoomSidecar on disk when unmigrated', (t) => {
  const repoCfg = path.join(SIDECAR_ROOT, 'config.json');
  if (!fs.existsSync(repoCfg)) {
    t.skip('repo sidecar/config.json not present');
    return;
  }
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'inchwise-legacy-fallback-'));
  const support = path.join(root, 'Application Support');
  const legacyModian = path.join(support, 'CutLoomSidecar', 'profiles', 'modian');
  fs.mkdirSync(legacyModian, { recursive: true });

  const loaded = loadConfig(repoCfg, { supportRoot: support });
  assert.equal(loaded.profiles['墨点实验室'].userDataDir, legacyModian);
  assert.equal(loaded.web.name, '积微');

  // Once migrated to Inchwise/sidecar via symlink, resolveProfileLocation points to Inchwise/sidecar.
  fs.rmSync(path.join(support, 'CutLoomSidecar'), { recursive: true, force: true });
  const newModian = path.join(support, 'Inchwise', 'sidecar', 'profiles', 'modian');
  fs.mkdirSync(newModian, { recursive: true });
  try {
    fs.symlinkSync('Inchwise/sidecar', path.join(support, 'CutLoomSidecar'));
    assert.equal(resolveProfileDir('modian', support), newModian);
    assert.equal(resolveProfileLocation('modian', support).conflict, false);
  } catch (err) {
    if (process.platform === 'win32' && (err?.code === 'EPERM' || err?.code === 'ENOTSUP')) {
      t.skip('Windows symlink creation requires Developer Mode or Admin privilege');
    } else {
      throw err;
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('loadConfig normalizes default CutLoomSidecar userDataDir under custom supportRoot', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'inchwise-custom-support-'));
  const support = path.join(root, 'Application Support');
  const cfgPath = path.join(root, 'config.json');
  fs.writeFileSync(cfgPath, JSON.stringify({
    profiles: {
      墨点实验室: {
        key: 'modian',
        chromePort: 9333,
        userDataDir: '~/Library/Application Support/CutLoomSidecar/profiles/modian',
      },
    },
  }));
  const loaded = loadConfig(cfgPath, { supportRoot: support });
  assert.equal(
    loaded.profiles['墨点实验室'].userDataDir,
    path.join(support, 'Inchwise', 'sidecar', 'profiles', 'modian')
  );
  fs.rmSync(root, { recursive: true, force: true });
});
