import assert from 'node:assert/strict';
import test from 'node:test';
import { loadConfig, resolveBrandProfile } from '../src/config.mjs';

test('dual-brand profile routing isolates chromePort and userDataDir', () => {
  const cfg = loadConfig();
  const modian = resolveBrandProfile('墨点实验室', cfg);
  const moyang = resolveBrandProfile('莫扬', cfg);
  assert.equal(modian.chromePort, 9333);
  assert.equal(moyang.chromePort, 9334);
  assert.notEqual(modian.userDataDir, moyang.userDataDir);
  assert.match(modian.userDataDir, /modian$/);
  assert.match(moyang.userDataDir, /moyang$/);
});
