import assert from 'node:assert/strict';
import test from 'node:test';
import { createChromeShim } from '../src/chrome-shim.mjs';

const profileDir = '/tmp/cutloom-profiles/modian';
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
  // Can't tell who owns the port (no lsof): carry on rather than block collecting.
  await shim('').launchChrome();
  await assert.rejects(shim(`${chrome} --user-data-dir=/tmp/cutloom-profiles/moyang`).launchChrome(), /不是「墨点实验室」的专用 Chrome/);
  await assert.rejects(shim(`${chrome} --user-data-dir=${profileDir}-old --remote-debugging-port=9333`).launchChrome(), /专用 Chrome/);
  await assert.rejects(shim(`${chrome} --remote-debugging-port=9333`).launchChrome(), /专用 Chrome/);
});

test('a Chrome started here listens on 127.0.0.1 only, with a private profile folder', async () => {
  let calls = 0;
  let launched = null;
  const modes = [];
  const s = shim('', {
    fetch: async (...a) => (calls++ === 0 ? Promise.reject(new Error('down')) : okFetch(...a)),
    spawn: (bin, args) => { launched = args; return { unref() {} }; },
    fs: { mkdirSync: (_p, o) => modes.push(o.mode), chmodSync: (_p, m) => modes.push(m) },
    processCommand: () => { throw new Error('a Chrome we started needs no ownership check'); },
  });
  await s.launchChrome();
  assert.ok(launched.includes('--remote-debugging-address=127.0.0.1'));
  assert.ok(launched.includes(`--user-data-dir=${profileDir}`));
  assert.deepEqual(modes, [0o700, 0o700]);
});
