import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { onAbort } from './abort.mjs';
import { createChromeShim } from './chrome-shim.mjs';
import { LOGIN_PAGES } from './config.mjs';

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
    const pubPath = this.config.pluginDir ? path.join(this.config.pluginDir, 'lib/publish.js') : '';
    const cdpPath = this.config.pluginDir ? path.join(this.config.pluginDir, 'lib/cdp.js') : '';
    if (!pubPath || !fs.existsSync(pubPath) || !fs.existsSync(cdpPath)) {
      globalThis.chrome = this.shim.chrome;
      this.pluginLibs = {
        pub: null,
        cdp: {
          evaluate: async (tabId, expression) => {
            const res = await this.shim.chrome.debugger.sendCommand(
              { tabId },
              'Runtime.evaluate',
              { expression, awaitPromise: true, returnByValue: true },
            );
            if (res?.exceptionDetails) {
              const msg = res.exceptionDetails.exception?.description
                || res.exceptionDetails.text
                || 'Runtime.evaluate failed';
              throw new Error(msg);
            }
            return res?.result?.value;
          },
        },
      };
      return this.pluginLibs;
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

  async checkTikTokLogin() {
    const url = LOGIN_PAGES.tiktok || 'https://www.tiktok.com/tiktokstudio';
    const sleepFn = this.deps.sleep || sleep;
    const t = await this.shim.chrome.tabs.create({ url, active: false });
    const forget = onAbort(() => this.shim.chrome.tabs.remove(t.id));
    try {
      for (let i = 0; i < 8; i++) {
        await sleepFn(2500);
        const tabInfo = this.shim.chrome.tabs.get
          ? await this.shim.chrome.tabs.get(t.id).catch(() => null)
          : null;
        const tabUrl = String(tabInfo?.url || '');
        if (/\/(login|passport|signin)/i.test(tabUrl)) {
          return { ok: false, reason: 'TikTok 没有登录（跳到了登录页）' };
        }
        const state = await this.evaluate(t.id, `(() => {
          const href = String(location.href || '');
          const text = (document.body && document.body.innerText) || '';
          const hasStudio = Boolean(document.querySelector('[data-e2e="profile-icon"], [data-e2e="upload-icon"], a[href^="/@"]'));
          return { href, text, hasStudio };
        })()`).catch(() => null);
        if (!state) continue;
        if (/\/(login|passport|signin)/i.test(state.href || '')) {
          return { ok: false, reason: 'TikTok 没有登录（跳到了登录页）' };
        }
        if (/Log in to TikTok|Use QR code|扫码登录|Sign up for TikTok/i.test(state.text || '')) {
          return { ok: false, reason: 'TikTok 没有登录（页面显示登录框）' };
        }
        if (state.hasStudio || /TikTok Studio|Upload|Analytics|Followers|上传|数据概览|粉丝/i.test(state.text || '')) {
          return { ok: true };
        }
      }
      return { ok: false, reason: 'TikTok 登录状态超时未确认' };
    } finally {
      forget();
      await this.shim.chrome.tabs.remove(t.id).catch(() => {});
    }
  }

  async checkLogin(ids) {
    const libs = await this.loadPlugin();
    await this.ensure();
    const adapters = libs.pub?.ADAPTERS || {};
    const pluginIds = ids.filter((id) => Boolean(adapters[id]));
    const nativeIds = ids.filter((id) => !adapters[id]);
    const out = pluginIds.length > 0
      ? await libs.pub.preflight(pluginIds, { keepTabs: false })
      : {};
    for (const id of nativeIds) {
      if (id === 'tiktok') {
        out[id] = await this.checkTikTokLogin();
      } else {
        out[id] = { ok: false, skipped: true, reason: '外部发布插件暂不支持该平台登录体检' };
      }
    }
    return out;
  }

  async openForLogin(urls) {
    await this.ensure({ foreground: true });
    for (const u of urls) {
      await this.shim.chrome.tabs.create({ url: u, active: true });
    }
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
