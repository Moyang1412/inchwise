#!/usr/bin/env node
import { execFileSync, spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { SIDECAR_ROOT, loadConfig } from './config.mjs';
import { fetchWidgetSummary } from './inchwise-bridge.mjs';

export function timingSafeTokenEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || !a || !b) return false;
  const bufA = Buffer.from(a, 'utf8');
  const bufB = Buffer.from(b, 'utf8');
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

export function makeThumbnailJPEG(srcPath, maxWidth = 480, cacheDir = path.join(SIDECAR_ROOT, 'data', 'thumbs')) {
  try {
    if (!srcPath || !fs.existsSync(srcPath)) return null;
    const st = fs.statSync(srcPath);
    const width = Math.max(120, Math.min(800, Number(maxWidth) || 480));
    const key = crypto.createHash('sha1').update(`${srcPath}|${st.mtimeMs}|${width}`).digest('hex');
    const outPath = path.join(cacheDir, `${key}.jpg`);
    if (fs.existsSync(outPath)) return fs.lstatSync(outPath).isFile() ? outPath : null;
    fs.mkdirSync(cacheDir, { recursive: true, mode: 0o700 });
    if (fs.existsSync('/usr/bin/sips')) {
      execFileSync('/usr/bin/sips', ['-Z', String(width), '-s', 'format', 'jpeg', '-s', 'formatOptions', '78', srcPath, '--out', outPath], { stdio: 'ignore', timeout: 20000 });
      if (fs.existsSync(outPath)) return fs.lstatSync(outPath).isFile() ? outPath : null;
    }
    return null;
  } catch {
    return null;
  }
}

function send(res, statusCode, body, contentType = 'application/json; charset=utf-8', extraHeaders = {}) {
  res.writeHead(statusCode, {
    'content-type': contentType,
    'cache-control': 'no-store',
    'x-inchwise-readonly': '1',
    'x-cutloom-readonly': '1', // kept for widgets installed before 3.0
    ...extraHeaders,
  });
  res.end(typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body));
}

/// The placeholder in config.example.json, or anything short enough to guess.
export function isWeakWidgetToken(token) {
  const value = String(token || '');
  return value.length < 24 || value === 'REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN';
}

/// A cover the widget may send: a real image file (by extension, symlinks resolved), never anything else on disk.
export function servableCoverPath(coverPath) {
  try {
    if (!coverPath) return null;
    const real = fs.realpathSync(coverPath);
    if (!/\.(jpe?g|png|webp|heic)$/i.test(real) || !fs.statSync(real).isFile()) return null;
    return real;
  } catch {
    return null;
  }
}

/// What the bytes are, not what the name says: a JPEG or PNG the phone can show, else null.
export function imageMime(buf) {
  if (!Buffer.isBuffer(buf) || buf.length < 8) return null;
  if (buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return 'image/jpeg';
  if (buf.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  return null;
}

function renderWidgetScript(fileName, baseUrl, token) {
  const filePath = path.join(SIDECAR_ROOT, 'widget', fileName);
  return fs.readFileSync(filePath, 'utf8')
    .replaceAll('__INCHWISE_URL__', baseUrl)
    .replaceAll('__WIDGET_TOKEN__', token);
}

function renderWidgetInstallHTML(loaderCode, baseUrl) {
  const escapedJSON = JSON.stringify(loaderCode).replace(/</g, '\\u003c');
  return `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>积微 iPhone 小组件安装</title>
<style>
  body { font-family: -apple-system, "PingFang SC", sans-serif; margin: 0; padding: 24px 18px 40px; background: #f5f5f7; color: #1d1d1f; line-height: 1.6; }
  .card { max-width: 640px; margin: 0 auto; background: #fff; border-radius: 16px; padding: 22px; box-shadow: 0 2px 12px rgba(0,0,0,0.06); }
  h1 { font-size: 22px; margin: 0 0 8px; }
  ol { padding-left: 20px; font-size: 14px; }
  li { margin: 6px 0; }
  button { width: 100%; height: 46px; border: 0; border-radius: 12px; background: #0071e3; color: #fff; font-size: 16px; font-weight: 600; margin: 14px 0; cursor: pointer; }
  pre { background: #f2f2f7; border-radius: 10px; padding: 12px; font-size: 11px; max-height: 220px; overflow: auto; white-space: pre-wrap; word-break: break-all; }
  .tip { font-size: 12px; color: #6e6e73; }
</style>
</head>
<body>
<div class="card">
  <h1>积微双品牌只读小组件</h1>
  <p class="tip">服务地址：<code>${baseUrl.replace(/</g, '&lt;')}</code>（仅展示积微已采纳生效的数据）</p>
  <ol>
    <li>App Store 下载安装 <b>Scriptable</b>（免费）。</li>
    <li>点击下方按钮复制小组件脚本。脚本整段装在手机上，之后只从这里取数字和封面，不再下载代码。</li>
    <li>在 Scriptable 中新建脚本、全选粘贴并命名为「积微看板」。</li>
    <li>在 iPhone 桌面或锁屏添加 Scriptable 小组件，Script 选「积微看板」。</li>
  </ol>
  <button id="copyBtn">复制小组件脚本</button>
  <p class="tip">该页与接口受只读 <code>widgetToken</code> 保护，不提供任何写入接口。如需失效，修改 <code>sidecar/config.json</code> 的 <code>widgetToken</code> 重启即可。</p>
  <pre id="codePre"></pre>
</div>
<script>
const code = ${escapedJSON};
document.getElementById('codePre').textContent = code;
document.getElementById('copyBtn').onclick = async () => {
  try {
    await navigator.clipboard.writeText(code);
    copyBtn.textContent = '已复制 ✓';
  } catch {
    const r = document.createRange();
    r.selectNodeContents(codePre);
    getSelection().removeAllRanges();
    getSelection().addRange(r);
    copyBtn.textContent = '请手动长按上方代码复制';
  }
};
</script>
</body>
</html>`;
}

export function fetchInchwiseWidgetSummary(config, opts = {}) {
  const raw = fetchWidgetSummary(config, opts);
  return {
    schemaVersion: raw.schemaVersion || 'cutloom-widget.v1',
    generatedAt: raw.generatedAt || new Date().toISOString(),
    activeOnly: true,
    name: config.web?.name || '积微',
    owner: config.web?.owner || '墨点实验室 · 莫扬',
    totalFollowers: raw.totalFollowers || 0,
    brands: raw.brands || [],
    latestEpisode: raw.latestEpisode || null,
    siteConversion: raw.siteConversion ?? null,
  };
}

export function createWidgetRequestHandler({
  config = loadConfig(),
  rootOverride,
  getSummary,
  thumbCacheDir = path.join(SIDECAR_ROOT, 'data', 'thumbs'),
} = {}) {
  const token = String(config.web?.widgetToken || '');
  const summaryLoader = getSummary || (() => fetchInchwiseWidgetSummary(config, { rootOverride }));

  return async function handleRequest(req, res) {
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      return send(res, 405, { error: 'Widget 网关严格只读，不支持写操作' });
    }
    const url = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
    const presentedToken = url.searchParams.get('t') || req.headers['x-widget-token'] || '';

    if (!token || !timingSafeTokenEqual(String(presentedToken), token)) {
      return send(res, 401, { error: '小组件只读口令无效或未配置 widgetToken' });
    }

    const baseUrl = config.web?.publicUrl || `${req.headers['x-forwarded-proto'] || 'http'}://${req.headers.host || `127.0.0.1:${config.web?.port || 8787}`}`;

    if (url.pathname === '/api/widget') {
      // The cover is fetched from /api/widget/img; the phone has no use for where it sits on this Mac.
      const summary = summaryLoader();
      if (summary.latestEpisode) {
        const { coverPath, ...episode } = summary.latestEpisode;
        summary.latestEpisode = { ...episode, hasCover: Boolean(coverPath) };
      }
      return send(res, 200, summary);
    }
    // The phone used to download and run code from here over plain HTTP on every refresh: anyone able to tamper
    // with the Wi-Fi traffic could have run their own. The whole widget is now pasted once; this route is gone.
    if (url.pathname === '/api/widget/code') {
      return send(res, 410, { error: '小组件已改为整段安装：请在积微「账号」页重新复制安装地址，再装一次' });
    }
    if (url.pathname === '/widget') {
      const widgetCode = renderWidgetScript('inchwise-widget.js', baseUrl, token);
      return send(res, 200, renderWidgetInstallHTML(widgetCode, baseUrl), 'text/html; charset=utf-8');
    }
    if (url.pathname === '/api/widget/img') {
      const summary = summaryLoader();
      const coverPath = servableCoverPath(summary.latestEpisode?.coverPath);
      if (!coverPath) {
        return send(res, 404, { error: '暂无已生效封面' });
      }
      // A thumbnail, or the original only when it's already a JPEG/PNG the phone can show.
      const thumbPath = makeThumbnailJPEG(coverPath, url.searchParams.get('w') || 480, thumbCacheDir);
      const chosen = thumbPath || (/\.(jpe?g|png)$/i.test(coverPath) ? coverPath : null);
      const bytes = chosen ? fs.readFileSync(chosen) : null;
      // A file named .png that isn't one (a cover imported under the wrong name) is never sent as-is.
      const mime = imageMime(bytes);
      if (!mime) return send(res, 404, { error: '封面无法转换' });
      return send(res, 200, bytes, mime, { 'cache-control': 'max-age=1800' });
    }

    return send(res, 404, { error: 'Not Found' });
  };
}

export function startTunnelIfConfigured(config) {
  if (!config.web?.tunnelEnabled) return null;
  if (!fs.existsSync('/opt/homebrew/bin/cloudflared') && !fs.existsSync('/usr/local/bin/cloudflared')) {
    console.warn('[widget] 已启用 tunnelEnabled，但本机未找到 cloudflared，跳过隧道启动');
    return null;
  }
  const port = Number(config.web?.port || 8787);
  const child = spawn('cloudflared', ['tunnel', '--url', `http://127.0.0.1:${port}`], {
    stdio: 'ignore',
    detached: true,
  });
  child.unref();
  return child;
}

export function startWidgetServer({
  config = loadConfig(),
  host = config.web?.host || '0.0.0.0',
  port = config.web?.port ?? 8787,
  rootOverride,
  getSummary,
  thumbCacheDir,
} = {}) {
  // Every way in (`widget-server.mjs`, `hub web`, the app's button) goes through here, so the check can't be skipped.
  if (isWeakWidgetToken(config.web?.widgetToken)) {
    return Promise.reject(new Error('请在 sidecar/config.json 中把 web.widgetToken 设成至少 24 位的随机口令后再启动小组件网关'));
  }
  const handler = createWidgetRequestHandler({ config, rootOverride, getSummary, thumbCacheDir });
  const server = http.createServer((req, res) => {
    Promise.resolve(handler(req, res)).catch((err) => {
      send(res, 500, { error: err.message });
    });
  });
  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(Number(port), host, () => {
      const addr = server.address();
      const actualPort = typeof addr === 'object' && addr ? addr.port : port;
      resolve({
        server,
        port: actualPort,
        url: `http://${host === '0.0.0.0' ? '127.0.0.1' : host}:${actualPort}`,
      });
    });
  });
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const cfg = loadConfig();
  const started = await startWidgetServer({ config: cfg }).catch((error) => {
    console.error(error.message);
    process.exit(1);
  });
  startTunnelIfConfigured(cfg);
  // The address only: the token stays out of logs (copy the install link from 积微's 账号 page).
  console.log(`积微只读小组件网关已启动：${started.url}（安装地址在积微「账号」页复制）`);
}
