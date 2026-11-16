#!/usr/bin/env node
import { execFileSync, spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { SIDECAR_ROOT, loadConfig } from './config.mjs';
import { fetchWidgetSummary } from './cutloom-bridge.mjs';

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
    if (fs.existsSync(outPath)) return outPath;
    fs.mkdirSync(cacheDir, { recursive: true });
    if (fs.existsSync('/usr/bin/sips')) {
      execFileSync('/usr/bin/sips', ['-Z', String(width), '-s', 'format', 'jpeg', '-s', 'formatOptions', '78', srcPath, '--out', outPath], { stdio: 'ignore', timeout: 20000 });
      if (fs.existsSync(outPath)) return outPath;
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
    'x-cutloom-readonly': '1',
    ...extraHeaders,
  });
  res.end(typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body));
}

function renderWidgetScript(fileName, baseUrl, token) {
  const filePath = path.join(SIDECAR_ROOT, 'widget', fileName);
  return fs.readFileSync(filePath, 'utf8')
    .replaceAll('__MAITIAN_URL__', baseUrl)
    .replaceAll('__WIDGET_TOKEN__', token);
}

function renderWidgetInstallHTML(loaderCode, baseUrl) {
  const escapedJSON = JSON.stringify(loaderCode).replace(/</g, '\\u003c');
  return `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>CutLoom iPhone 小组件安装</title>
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
  <h1>CutLoom 双品牌只读小组件</h1>
  <p class="tip">服务地址：<code>${baseUrl.replace(/</g, '&lt;')}</code>（仅展示 CutLoom 已采纳生效数据）</p>
  <ol>
    <li>App Store 下载安装 <b>Scriptable</b>（免费）。</li>
    <li>点击下方按钮复制自动加载器脚本（只粘贴这一次，后续随端自动更新）。</li>
    <li>在 Scriptable 中新建脚本、全选粘贴并命名为「CutLoom 看板」。</li>
    <li>在 iPhone 桌面或锁屏添加 Scriptable 小组件，Script 选「CutLoom 看板」。</li>
  </ol>
  <button id="copyBtn">复制小组件加载器脚本</button>
  <p class="tip">该页与接口受只读 <code>widgetToken</code> 保护，不提供任何写入接口。如需失效，修改 <code>sidecar/config.json</code> 的 <code>widgetToken</code> 重启即可。</p>
  <pre id="codePre"></pre>
</div>
<script>
const code = ${escapedJSON};
document.getElementById('codePre').textContent = code;
document.getElementById('copyBtn').onclick = async () => {
  try {
    await navigator.clipboard.writeText(code);
    copyBtn.textContent = '已复制加载器 ✓';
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

export function fetchCutLoomWidgetSummary(config, opts = {}) {
  const raw = fetchWidgetSummary(config, opts);
  return {
    schemaVersion: raw.schemaVersion || 'cutloom-widget.v1',
    generatedAt: raw.generatedAt || new Date().toISOString(),
    activeOnly: true,
    name: config.web?.name || 'CutLoom',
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
  const summaryLoader = getSummary || (() => fetchCutLoomWidgetSummary(config, { rootOverride }));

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
      return send(res, 200, summaryLoader());
    }
    if (url.pathname === '/api/widget/code') {
      return send(res, 200, renderWidgetScript('maitian-widget.js', baseUrl, token), 'text/javascript; charset=utf-8');
    }
    if (url.pathname === '/widget') {
      const loaderCode = renderWidgetScript('maitian-loader.js', baseUrl, token);
      return send(res, 200, renderWidgetInstallHTML(loaderCode, baseUrl), 'text/html; charset=utf-8');
    }
    if (url.pathname === '/api/widget/img') {
      const summary = summaryLoader();
      const coverPath = summary.latestEpisode?.coverPath;
      if (!coverPath || !fs.existsSync(coverPath)) {
        return send(res, 404, { error: '暂无已生效封面' });
      }
      const thumbPath = makeThumbnailJPEG(coverPath, url.searchParams.get('w') || 480, thumbCacheDir);
      const chosen = thumbPath || coverPath;
      const mime = chosen.endsWith('.jpg') || chosen.endsWith('.jpeg') ? 'image/jpeg' : 'image/png';
      return send(res, 200, fs.readFileSync(chosen), mime, { 'cache-control': 'max-age=1800' });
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
  if (!cfg.web?.widgetToken || cfg.web.widgetToken === 'REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN') {
    console.error('请在 sidecar/config.json 中配置强随机 web.widgetToken 后再启动只读小组件网关');
    process.exit(1);
  }
  const started = await startWidgetServer({ config: cfg });
  startTunnelIfConfigured(cfg);
  console.log(`CutLoom 只读 Widget 网关已启动：${started.url}/widget?t=${encodeURIComponent(cfg.web.widgetToken)}`);
}
