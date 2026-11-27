import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { chromium } from 'playwright';

function findPlaywrightBrowserInCache() {
  const roots = [];
  if (process.env.PLAYWRIGHT_BROWSERS_PATH && process.env.PLAYWRIGHT_BROWSERS_PATH !== '0') {
    roots.push(process.env.PLAYWRIGHT_BROWSERS_PATH);
  }
  if (process.platform === 'darwin') {
    roots.push(path.join(os.homedir(), 'Library', 'Caches', 'ms-playwright'));
  } else if (process.platform === 'win32') {
    if (process.env.LOCALAPPDATA) {
      roots.push(path.join(process.env.LOCALAPPDATA, 'ms-playwright'));
    }
  } else {
    roots.push(path.join(os.homedir(), '.cache', 'ms-playwright'));
  }

  const candidates = [];
  for (const cacheRoot of roots) {
    if (!fs.existsSync(cacheRoot)) continue;
    let entries = [];
    try {
      entries = fs.readdirSync(cacheRoot, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (!entry.isDirectory()) continue;
      if (!entry.name.startsWith('chromium_headless_shell-') && !entry.name.startsWith('chromium-')) continue;
      const revMatch = entry.name.match(/-(\d+)$/);
      const rev = revMatch ? Number(revMatch[1]) : 0;
      const dir = path.join(cacheRoot, entry.name);
      const possibleBins = process.platform === 'darwin'
        ? [
          path.join(dir, 'chrome-headless-shell-mac-arm64', 'chrome-headless-shell'),
          path.join(dir, 'chrome-headless-shell-mac-x64', 'chrome-headless-shell'),
          path.join(dir, 'chrome-mac-arm64', 'Google Chrome for Testing.app', 'Contents', 'MacOS', 'Google Chrome for Testing'),
          path.join(dir, 'chrome-mac-x64', 'Google Chrome for Testing.app', 'Contents', 'MacOS', 'Google Chrome for Testing'),
        ]
        : process.platform === 'win32'
          ? [
            path.join(dir, 'chrome-headless-shell-win64', 'chrome-headless-shell.exe'),
            path.join(dir, 'chrome-win', 'chrome.exe'),
          ]
          : [
            path.join(dir, 'chrome-headless-shell-linux', 'chrome-headless-shell'),
            path.join(dir, 'chrome-linux', 'chrome'),
          ];
      for (const bin of possibleBins) {
        if (fs.existsSync(bin)) {
          const isFullChromium = entry.name.startsWith('chromium-');
          candidates.push({ bin, rev, isFullChromium });
        }
      }
    }
  }

  candidates.sort((a, b) => {
    if (a.isFullChromium !== b.isFullChromium) return a.isFullChromium ? -1 : 1;
    return b.rev - a.rev;
  });
  return candidates[0]?.bin || null;
}

export function resolveChromiumExecutablePath() {
  const envBin = process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH;
  if (envBin && fs.existsSync(envBin)) {
    return envBin;
  }
  try {
    const pwBin = chromium.executablePath();
    if (pwBin && fs.existsSync(pwBin)) {
      return pwBin;
    }
  } catch {
    // fallback to cache scan
  }
  const cached = findPlaywrightBrowserInCache();
  if (cached) return cached;
  throw new Error('No cached Playwright Chromium executable found (checked playwright.executablePath and ms-playwright cache)');
}

export async function launchHeadlessBrowser(options = {}) {
  const executablePath = options.executablePath || resolveChromiumExecutablePath();
  return chromium.launch({
    headless: true,
    executablePath,
    ...options,
  });
}

export function createAppDriver({ mode = 'selfcheck', sandbox, mocks, appBin = null, uiUrl = null } = {}) {
  assert.ok(sandbox && sandbox.root, 'AppDriver requires a valid sandbox');

  const buildLaunchSpec = (extraEnv = {}) => {
    const mockEnv = mocks?.env || {};
    const env = sandbox.sanitizedChildEnv({
      ...mockEnv,
      ...extraEnv,
      INCHWISE_ROOT: sandbox.root,
    });
    return {
      mode,
      appBin,
      uiUrl,
      args: ['--root', sandbox.root],
      env,
    };
  };

  const verifyBinaryLaunchContract = async () => {
    if (appBin && !fs.existsSync(appBin)) {
      throw new Error(`App binary not found at --app-bin: ${appBin}`);
    }
    if (uiUrl) {
      let res;
      try {
        res = await fetch(uiUrl, { signal: AbortSignal.timeout(3000) });
      } catch (err) {
        throw new Error(`UI URL unreachable (${uiUrl}): ${err instanceof Error ? err.message : String(err)}`);
      }
      if (!res.ok) {
        throw new Error(`UI URL returned HTTP ${res.status}: ${uiUrl}`);
      }
    }
    if (mode === 'app' && !appBin && !uiUrl) {
      throw new Error('--mode app requires --app-bin <path> or --ui-url <url>');
    }
    return buildLaunchSpec();
  };

  const launchAppProcess = async ({ extraArgs = [], extraEnv = {} } = {}) => {
    if (!appBin) {
      throw new Error('Cannot launch app process without --app-bin');
    }
    if (!fs.existsSync(appBin)) {
      throw new Error(`App binary does not exist: ${appBin}`);
    }
    const spec = buildLaunchSpec(extraEnv);
    const child = sandbox.spawnTracked(appBin, [...spec.args, ...extraArgs], {
      cwd: sandbox.root,
      env: spec.env,
    });
    return { child, spec };
  };

  const withPage = async ({ html = null, url = null, colorScheme = 'light' } = {}, fn) => {
    const browser = await launchHeadlessBrowser();
    try {
      const context = await browser.newContext({
        colorScheme,
        viewport: { width: 1280, height: 800 },
      });
      const page = await context.newPage();
      if (url) {
        await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 10000 });
      } else if (html) {
        await page.setContent(html, { waitUntil: 'domcontentloaded' });
      }
      return await fn(page, context, browser);
    } finally {
      await browser.close();
    }
  };

  return {
    mode,
    sandbox,
    mocks,
    appBin,
    uiUrl,
    resolveChromiumExecutablePath,
    buildLaunchSpec,
    verifyBinaryLaunchContract,
    launchAppProcess,
    launchHeadlessBrowser,
    withPage,
  };
}
