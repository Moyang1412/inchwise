import { execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/// Chrome processes this Node process started: quit on SIGTERM (the app's timeout) so no signed-in Chrome is left
/// with its debugging port open after the run that opened it is gone.
const launchedPids = new Set();
export function killLaunchedChrome() {
  for (const pid of launchedPids) {
    try { process.kill(pid, 'SIGTERM'); } catch {}
  }
  launchedPids.clear();
}

export function createChromeShim(profileCfg, deps = {}) {
  const port = Number(profileCfg.chromePort);
  const profileDir = profileCfg.userDataDir;
  const chromeBin = profileCfg.chromeBin || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  const fetchImpl = deps.fetch || globalThis.fetch;
  const WebSocketImpl = deps.WebSocket || globalThis.WebSocket;
  const spawnImpl = deps.spawn || spawn;
  const fsImpl = deps.fs || fs;
  const processCommand = deps.processCommand || listeningCommand;

  if (!port || !profileDir) {
    throw new Error(`品牌 Chrome Profile 配置不完整：port=${port}, userDataDir=${profileDir}`);
  }

  let ws = null;
  let seq = 0;
  let connecting = null;
  let nextTab = 1000;
  const waiting = new Map();
  const tabs = new Map();
  const byTarget = new Map();
  // This run started the Chrome (rather than finding the one opened for 登录): it may close it when done.
  let launchedHere = false;
  // The port's owner was checked for this connection: no lsof/ps on every tab.
  let verified = false;
  let childPid = null;

  async function version() {
    const r = await fetchImpl(`http://127.0.0.1:${port}/json/version`, { signal: AbortSignal.timeout(2000) });
    if (!r.ok) throw new Error(`HTTP ${r.status}`);
    return r.json();
  }

  /// A Chrome already on this port must be this brand's: a different profile there would hand one brand's
  /// signed-in sessions to the other (or to whatever else took the port).
  function assertOwnProfile() {
    if (verified) return;
    const command = processCommand(port);
    if (!command) {
      // Nobody can say whose Chrome this is: stop rather than read (or later close) another session.
      throw new Error(`说不清端口 ${port} 上运行的是谁的 Chrome，已停止，没有读取任何页面`);
    }
    const candidates = [profileDir];
    const support = process.env.INCHWISE_SUPPORT || path.join(process.env.HOME || '/tmp', 'Library', 'Application Support');
    const key = profileCfg.key || path.basename(profileDir);
    const legacy = path.join(support, 'CutLoomSidecar', 'profiles', key);
    const current = path.join(support, 'Inchwise', 'sidecar', 'profiles', key);
    for (const candidate of [legacy, current]) {
      if (!candidates.includes(candidate)) candidates.push(candidate);
    }
    const sameDirectory = (a, b) => {
      try { const sa = fsImpl.statSync(a); const sb = fsImpl.statSync(b); return sa.dev === sb.dev && sa.ino === sb.ino; }
      catch { return false; }
    };
    // Match the complete argument. Searching each known path also handles spaces in a profile folder while keeping
    // the strict prefix boundary (profiles/modian must not match profiles/modian-old).
    const own = candidates.some((candidate) => {
      const flag = `--user-data-dir=${candidate}`;
      const at = command.indexOf(flag);
      if (at < 0 || !/^(\s|$)/.test(command.slice(at + flag.length, at + flag.length + 1))) return false;
      return candidate === profileDir || sameDirectory(candidate, profileDir);
    });
    if (!own) {
      throw new Error(`端口 ${port} 上运行的不是「${profileCfg.brand}」的专用 Chrome，已停止，没有读取任何页面`);
    }
    verified = true;
  }

  async function launchChrome({ foreground = false } = {}) {
    let running = true;
    try {
      await version();
    } catch {
      running = false;
    }
    if (running) {
      assertOwnProfile();
    } else {
      // Signed-in sessions live here: only this user may read the folder.
      fsImpl.mkdirSync(profileDir, { recursive: true, mode: 0o700 });
      const args = [
        `--user-data-dir=${profileDir}`,
        `--remote-debugging-port=${port}`,
        '--remote-debugging-address=127.0.0.1',
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-backgrounding-occluded-windows',
        '--disable-renderer-backgrounding',
        '--disable-background-timer-throttling',
        '--window-size=1500,1000',
      ];
      // Only what Chrome needs from the environment: no webhooks or keys for the pages it opens.
      const env = Object.fromEntries(['HOME', 'USER', 'LOGNAME', 'PATH', 'TMPDIR', 'LANG', 'LC_ALL', '__CF_USER_TEXT_ENCODING']
        .filter((k) => process.env[k] !== undefined).map((k) => [k, process.env[k]]));
      const child = spawnImpl(chromeBin, args, { detached: true, stdio: 'ignore', env });
      if (child && typeof child.unref === 'function') child.unref();
      if (child?.pid) {
        childPid = child.pid;
        launchedPids.add(child.pid);
      }
      for (let i = 0; i < 30; i++) {
        await sleep(500);
        try {
          await version();
          break;
        } catch {
          if (i === 29) throw new Error(`品牌「${profileCfg.brand}」专用 Chrome（端口 ${port}）启动超时`);
        }
      }
      // Something else may have taken the port while ours started: check who answers before using or closing it.
      verified = false;
      assertOwnProfile();
      launchedHere = true;
    }
    try { fsImpl.chmodSync(profileDir, 0o700); } catch {}
    if (foreground) {
      try {
        const pid = execFileSync('lsof', ['-ti', `tcp:${port}`, '-sTCP:LISTEN']).toString().trim().split('\n')[0];
        if (pid) {
          execFileSync('osascript', ['-e', `tell application "System Events" to set frontmost of (first process whose unix id is ${pid}) to true`]);
        }
      } catch {
        // Optional foreground bring-up
      }
    }
  }

  function raw(method, params = {}, sessionId) {
    return new Promise((resolve, reject) => {
      const id = ++seq;
      waiting.set(id, { resolve, reject });
      ws.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
      setTimeout(() => {
        if (waiting.has(id)) {
          waiting.delete(id);
          reject(new Error(`${method} 超时`));
        }
      }, 180000).unref();
    });
  }

  async function doConnect() {
    await launchChrome();
    const v = await version();
    const sock = new WebSocketImpl(v.webSocketDebuggerUrl);
    await new Promise((res, rej) => {
      sock.onopen = res;
      sock.onerror = () => rej(new Error(`连不上「${profileCfg.brand}」Chrome 调试端口 ${port}`));
    });
    ws = sock;
    ws.onmessage = (ev) => {
      const m = JSON.parse(ev.data);
      if (m.id && waiting.has(m.id)) {
        const w = waiting.get(m.id);
        waiting.delete(m.id);
        m.error ? w.reject(new Error(m.error.message || String(m.error))) : w.resolve(m.result);
        return;
      }
      // Prevent "Leave site?" modal dialogs from blocking unattended CDP tabs
      if (m.method === 'Page.javascriptDialogOpening' && m.sessionId) {
        raw('Page.handleJavaScriptDialog', { accept: true }, m.sessionId).catch(() => {});
      }
      if (m.method === 'Target.targetDestroyed') {
        const t = byTarget.get(m.params?.targetId);
        if (t) {
          tabs.delete(t);
          byTarget.delete(m.params.targetId);
        }
      }
    };
    ws.onclose = () => {
      ws = null;
      // A new connection may reach a different Chrome on the same port: check its owner again.
      verified = false;
      for (const w of waiting.values()) w.reject(new Error('专用 Chrome 连接已断开'));
      waiting.clear();
      tabs.clear();
      byTarget.clear();
    };
    await raw('Target.setDiscoverTargets', { discover: true });
  }

  function connect() {
    if (ws && ws.readyState === 1) return Promise.resolve();
    return (connecting ||= doConnect().finally(() => { connecting = null; }));
  }

  function tabOf(id) {
    const t = tabs.get(id);
    if (!t) throw new Error(`No tab with id: ${id}.`);
    return t;
  }

  async function session(id) {
    const t = tabOf(id);
    if (!t.sessionId) {
      t.sessionId = (await raw('Target.attachToTarget', { targetId: t.targetId, flatten: true })).sessionId;
      await raw('Page.enable', {}, t.sessionId).catch(() => {});
    }
    return t.sessionId;
  }

  const chrome = {
    runtime: { id: `cutloom-sidecar-${profileCfg.key}` },
    scripting: {
      executeScript: async () => {
        throw new Error('专用 Chrome 直连模式下不支持 chrome.scripting');
      },
    },
    tabs: {
      async create({ url, active = false }) {
        await connect();
        const { targetId } = await raw('Target.createTarget', { url: url || 'about:blank', background: !active });
        const id = nextTab++;
        tabs.set(id, { targetId });
        byTarget.set(targetId, id);
        return { id, url, windowId: port };
      },
      async get(id) {
        await connect();
        const { targetInfo } = await raw('Target.getTargetInfo', { targetId: tabOf(id).targetId });
        return { id, url: targetInfo.url, title: targetInfo.title, windowId: port };
      },
      async query() {
        return [];
      },
      async update(id, { active } = {}) {
        await connect();
        if (active) await raw('Target.activateTarget', { targetId: tabOf(id).targetId });
        return { id };
      },
      async remove(ids) {
        await connect();
        for (const id of [].concat(ids)) {
          const t = tabs.get(id);
          if (!t) continue;
          await session(id).catch(() => {});
          await raw('Target.closeTarget', { targetId: t.targetId }).catch(() => {});
        }
      },
    },
    debugger: {
      onDetach: { addListener() {} },
      async attach({ tabId }) {
        await connect();
        await session(tabId);
      },
      async detach() {},
      async sendCommand({ tabId }, method, params) {
        await connect();
        const sid = await session(tabId);
        return raw(method, params, sid);
      },
    },
    windows: {
      async getAll() {
        return [{ id: port, focused: false }];
      },
      async getCurrent() {
        return { id: port };
      },
      async update() {
        return { id: port };
      },
    },
  };

  async function adoptTargets(re) {
    await connect();
    const { targetInfos } = await raw('Target.getTargets');
    const out = [];
    for (const info of targetInfos || []) {
      if (info.type !== 'page' || !re.test(info.url || '')) continue;
      let id = byTarget.get(info.targetId);
      if (!id) {
        id = nextTab++;
        tabs.set(id, { targetId: info.targetId });
        byTarget.set(info.targetId, id);
      }
      await session(id).catch(() => {});
      out.push(id);
    }
    return out;
  }

  function closeConnection() {
    if (ws) {
      try { ws.close(); } catch {}
      ws = null;
    }
  }

  /// After an unattended run: quit the Chrome this run started, so its debugging port (full control of the signed-in
  /// sessions for anything on this Mac) doesn't stay open. A Chrome the user opened to sign in is left alone.
  async function shutdownIfLaunched() {
    if (launchedHere && ws && ws.readyState === 1) {
      await raw('Browser.close').catch(() => {});
    } else if (launchedHere && childPid) {
      // Started, but never connected (an early failure): quit the process we spawned.
      try { process.kill(childPid, 'SIGTERM'); } catch {}
    }
    if (childPid) launchedPids.delete(childPid);
    childPid = null;
    launchedHere = false;
    verified = false;
    closeConnection();
  }

  return { profileCfg, launchChrome, adoptTargets, closeConnection, shutdownIfLaunched, chrome };
}

/// The command line of the process listening on `port`, or '' when that can't be told (no lsof, nothing listening).
function listeningCommand(port) {
  try {
    const pid = execFileSync('lsof', ['-ti', `tcp:${port}`, '-sTCP:LISTEN'], { stdio: ['ignore', 'pipe', 'ignore'] })
      .toString().trim().split('\n')[0];
    if (!pid) return '';
    return execFileSync('ps', ['-ww', '-o', 'command=', '-p', pid], { stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
  } catch {
    return '';
  }
}
