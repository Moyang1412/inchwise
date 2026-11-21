import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { onAbort } from './abort.mjs';
import { createChromeShim } from './chrome-shim.mjs';

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export class ChromeDriver {
  constructor(config, profileCfg, deps = {}) {
    this.config = config;
    this.profileCfg = profileCfg;
    this.deps = deps;
    this.shim = deps.shim || createChromeShim(profileCfg, deps);
    this.pluginLibs = deps.pluginLibs || null;
  }

  async loadPlugin() {
    if (this.pluginLibs) {
      globalThis.chrome = this.shim.chrome;
      return this.pluginLibs;
    }
    const pubPath = path.join(this.config.pluginDir, 'lib/publish.js');
    const cdpPath = path.join(this.config.pluginDir, 'lib/cdp.js');
    if (!fs.existsSync(pubPath) || !fs.existsSync(cdpPath)) {
      throw new Error(`找不到 mdldm-maitian-publisher 插件目录或核心模块：${this.config.pluginDir}`);
    }
    globalThis.chrome = this.shim.chrome;
    const pub = await import(pathToFileURL(pubPath).href);
    const cdp = await import(pathToFileURL(cdpPath).href);
    this.pluginLibs = { pub, cdp };
    return this.pluginLibs;
  }

  async ensure(opts = {}) {
    globalThis.chrome = this.shim.chrome;
    await this.shim.launchChrome(opts);
  }

  async evaluate(tabId, expr) {
    const libs = await this.loadPlugin();
    return libs.cdp.evaluate(tabId, expr);
  }

  async withTab(url, fn, { wait = 8000 } = {}) {
    await this.ensure();
    const t = await this.shim.chrome.tabs.create({ url, active: false });
    // Stopped mid-read: close this tab too, or it keeps reading in a Chrome someone else may take next.
    const forget = onAbort(() => this.shim.chrome.tabs.remove(t.id));
    try {
      await sleep(wait);
      return await fn(t.id);
    } finally {
      forget();
      await this.shim.chrome.tabs.remove(t.id).catch(() => {});
    }
  }

  async checkLogin(ids) {
    const libs = await this.loadPlugin();
    await this.ensure();
    return libs.pub.preflight(ids, { keepTabs: false });
  }

  async runBatch(project, batch, onState) {
    const libs = await this.loadPlugin();
    await this.ensure();
    const states = await libs.pub.run(project, {
      rootPath: path.dirname(project.absDir),
      platforms: batch,
      onChange: (st) => onState(st),
      shouldStop: () => false,
    });
    return Object.values(states);
  }

  async links(project, ids) {
    const libs = await this.loadPlugin();
    await this.ensure();
    return libs.pub.collectLinks(project, ids, {});
  }

  async openForLogin(urls) {
    await this.ensure({ foreground: true });
    for (const u of urls) {
      await this.shim.chrome.tabs.create({ url: u, active: true });
    }
  }

  async screenshot(tabId) {
    const libs = await this.loadPlugin();
    const params = { format: 'jpeg', quality: 70 };
    if (libs.cdp?.send) {
      const r = await libs.cdp.send(tabId, 'Page.captureScreenshot', params);
      return Buffer.from(r.data, 'base64');
    }
    const r = await this.shim.chrome.debugger.sendCommand({ tabId }, 'Page.captureScreenshot', params);
    return Buffer.from(r.data, 'base64');
  }

  async close() {
    this.shim.closeConnection();
  }

  /// Quits the Chrome only if this run started it (see chrome-shim `shutdownIfLaunched`).
  async shutdownIfStarted() {
    if (this.shim.shutdownIfLaunched) await this.shim.shutdownIfLaunched();
    else this.shim.closeConnection();
  }
}
