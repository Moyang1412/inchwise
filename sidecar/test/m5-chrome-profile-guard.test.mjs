import assert from 'node:assert/strict';
import test from 'node:test';
import { createChromeShim } from '../src/chrome-shim.mjs';

const profileDir = '/tmp/inchwise-profiles/modian';
const okFetch = async () => ({ ok: true, json: async () => ({ webSocketDebuggerUrl: 'ws://127.0.0.1:1/x' }) });
const quietFs = { mkdirSync() {}, chmodSync() {} };
const shim = (command, extra = {}) => createChromeShim(
  { brand: '墨点实验室', chromePort: 9333, userDataDir: profileDir },
  { fetch: okFetch, fs: quietFs, processCommand: () => command, spawn: () => { throw new Error('must not launch'); }, ...extra },
);

test('a Chrome already on the port is used only when it runs this brand\'s own profile', async () => {
  const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  await shim(`${chrome} --user-data-dir=${profileDir} --remote-debugging-port=9333`).launchChrome();
  await shim(`${chrome} --remote-debugging-port=9333 --user-data-dir=${profileDir}`).launchChrome();
  // Can't tell who owns the port: stop rather than read someone else's sessions.
  await assert.rejects(shim('').launchChrome(), /说不清端口 9333/);
  await assert.rejects(shim(`${chrome} --user-data-dir=/tmp/inchwise-profiles/moyang`).launchChrome(), /不是「墨点实验室」的专用 Chrome/);
  await assert.rejects(shim(`${chrome} --user-data-dir=${profileDir}-old --remote-debugging-port=9333`).launchChrome(), /专用 Chrome/);
  await assert.rejects(shim(`${chrome} --remote-debugging-port=9333`).launchChrome(), /专用 Chrome/);
});

test('a Chrome started here listens on 127.0.0.1 only, with a private profile folder and no secrets', async () => {
  let calls = 0;
  let launched = null;
  let childEnv = null;
  const modes = [];
  process.env.FEISHU_WEBHOOK_TEST_ONLY = 'https://example.invalid/hook';
  const s = shim(`chrome --user-data-dir=${profileDir} --remote-debugging-port=9333`, {
    fetch: async (...a) => (calls++ === 0 ? Promise.reject(new Error('down')) : okFetch(...a)),
    spawn: (bin, args, opts) => { launched = args; childEnv = opts.env; return { unref() {} }; },
    fs: { mkdirSync: (_p, o) => modes.push(o.mode), chmodSync: (_p, m) => modes.push(m) },
  });
  await s.launchChrome();
  delete process.env.FEISHU_WEBHOOK_TEST_ONLY;
  assert.ok(launched.includes('--remote-debugging-address=127.0.0.1'));
  assert.ok(launched.includes(`--user-data-dir=${profileDir}`));
  assert.deepEqual(modes, [0o700, 0o700]);
  assert.equal(childEnv.FEISHU_WEBHOOK_TEST_ONLY, undefined);
  assert.equal(childEnv.HOME, process.env.HOME);
});

test('a port taken by another Chrome while ours starts is refused, and nothing is closed there', async () => {
  let calls = 0;
  const s = shim('chrome --user-data-dir=/somewhere/else', {
    fetch: async (...a) => (calls++ === 0 ? Promise.reject(new Error('down')) : okFetch(...a)),
    spawn: () => ({ unref() {} }),
  });
  await assert.rejects(s.launchChrome(), /不是「墨点实验室」的专用 Chrome/);
  await s.shutdownIfLaunched();
});

test('two tasks can\'t both take one brand\'s Chrome', async () => {
  const { openSidecarDB } = await import('../src/db.mjs');
  const db = openSidecarDB(':memory:');
  assert.equal(db.acquireLease('modian', 'a'), true);
  assert.equal(db.acquireLease('modian', 'b'), false);
  assert.equal(db.acquireLease('modian', 'a'), true, 'the holder may renew');
  db.releaseLease('modian', 'a');
  assert.equal(db.acquireLease('modian', 'b', -1), true, 'free again after release');
  assert.equal(db.acquireLease('modian', 'c'), true, 'an expired lease can be taken');
  db.close();
});

test('a browser profile writes to the one 积微 brand it names, never a guess between two', async () => {
  const { resolveTargetBrand } = await import('../src/inchwise-bridge.mjs');
  const acc = (brand) => ({ enabled: true, brand, platform: 'B站' });
  assert.equal(resolveTargetBrand([acc('莫扬Moyang'), acc('墨点实验室')], '莫扬'), '莫扬Moyang');
  assert.equal(resolveTargetBrand([acc('莫扬'), acc('莫扬Moyang')], '莫扬'), '莫扬');
  assert.equal(resolveTargetBrand([acc('莫扬Moyang'), acc('莫扬工作室')], '莫扬'), null);
  assert.equal(resolveTargetBrand([acc('墨点实验室')], '莫扬'), null);
});

test('a renamed brand keeps its browser, and the built-in fallback never adds a second profile on it', async () => {
  const { loadConfig, resolveBrandProfile } = await import('../src/config.mjs');
  const fsMod = await import('node:fs');
  const osMod = await import('node:os');
  const pathMod = await import('node:path');
  const dir = fsMod.mkdtempSync(pathMod.join(osMod.tmpdir(), 'inchwise-cfg-'));
  const write = (profiles) => {
    const file = pathMod.join(dir, `c${Math.random().toString(16).slice(2)}.json`);
    fsMod.writeFileSync(file, JSON.stringify({ profiles }));
    return loadConfig(file);
  };
  try {
    const renamed = write({ 莫扬Moyang: { key: 'moyang', chromePort: 9334 }, 墨点实验室: { key: 'modian', chromePort: 9333 } });
    assert.deepEqual(Object.keys(renamed.profiles).sort(), ['墨点实验室', '莫扬Moyang'].sort());
    assert.equal(resolveBrandProfile('莫扬', renamed).brand, '莫扬Moyang');
    assert.match(resolveBrandProfile('莫扬', renamed).userDataDir, /profiles[\\/]moyang$/);

    // An older config still says 「莫扬」: it keeps working, with no extra 「莫扬Moyang」 beside it.
    const old = write({ 莫扬: { chromePort: 9334 } });
    assert.deepEqual(Object.keys(old.profiles).sort(), ['墨点实验室', '莫扬'].sort());
    assert.match(old.profiles['莫扬'].userDataDir, /profiles[\\/]moyang$/);
    const ports = Object.values(old.profiles).map((p) => p.chromePort);
    assert.equal(new Set(ports).size, ports.length);
  } finally {
    fsMod.rmSync(dir, { recursive: true, force: true });
  }
});
