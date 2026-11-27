import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {
  computeContrastRatio,
  computeRelativeLuminance,
  parseCssColor,
} from './visual.mjs';

export const DOMAIN_B_TOKENS = {
  light: {
    paper: '#FFFFFF',
    warmPaper: '#FAF8F5',
    sidebarPaper: '#F9F9F8',
    cardPaper: '#FFFFFF',
    subtlePaper: '#F7F7F6',
    ink: '#1A1A1D',
    inkMuted: '#595961',
    brandBlue: '#298FFA',
    brandCoral: '#F25780',
    inkBorder: 'rgba(26, 26, 29, 0.24)',
    inkStrongBorder: 'rgba(26, 26, 29, 0.72)',
  },
  dark: {
    paper: '#151518',
    sidebarPaper: '#19191C',
    sidebarPaperAlt: '#19191D',
    cardPaper: '#1D1D21',
    subtlePaper: '#232328',
    ink: '#F1F0EB',
    inkMuted: '#A3A3AB',
    brandBlue: '#4DB8FF',
    brandCoral: '#FF7399',
    inkBorder: 'rgba(241, 240, 235, 0.24)',
    inkStrongBorder: 'rgba(241, 240, 235, 0.72)',
  },
};

export function loadDomainBFixtures(fixturesDir) {
  const sketchbook = JSON.parse(
    fs.readFileSync(path.join(fixturesDir, 'domain-b-sketchbook-fixtures.json'), 'utf8'),
  );
  const trayCard = JSON.parse(
    fs.readFileSync(path.join(fixturesDir, 'domain-b-tray-card-fixtures.json'), 'utf8'),
  );
  return { sketchbook, trayCard };
}

export async function normalizeCssColorInPage(page, colorStr) {
  return page.evaluate((raw) => {
    const canvas = document.createElement('canvas');
    canvas.width = 1;
    canvas.height = 1;
    const ctx = canvas.getContext('2d');
    if (!ctx) return null;
    ctx.clearRect(0, 0, 1, 1);
    ctx.fillStyle = 'rgba(0, 0, 0, 0)';
    ctx.fillStyle = raw;
    ctx.fillRect(0, 0, 1, 1);
    const data = ctx.getImageData(0, 0, 1, 1).data;
    return {
      r: data[0],
      g: data[1],
      b: data[2],
      a: Number((data[3] / 255).toFixed(4)),
    };
  }, colorStr);
}

export async function installMockCorsBridge(page, baseUrls = {}) {
  const allowedOrigins = new Set(
    Object.values(baseUrls)
      .filter(Boolean)
      .map((u) => {
        try {
          return new URL(u).origin;
        } catch {
          return null;
        }
      })
      .filter(Boolean),
  );
  if (allowedOrigins.size === 0) return;

  await page.route('http://127.0.0.1:*/**', async (route) => {
    const req = route.request();
    let origin = null;
    try {
      origin = new URL(req.url()).origin;
    } catch {
      return route.fallback();
    }
    if (!allowedOrigins.has(origin)) {
      return route.fallback();
    }

    const corsHeaders = {
      'access-control-allow-origin': '*',
      'access-control-allow-methods': 'GET, POST, PUT, DELETE, OPTIONS',
      'access-control-allow-headers': '*',
      'access-control-expose-headers': 'content-range, accept-ranges, content-length',
    };

    if (req.method() === 'OPTIONS') {
      return route.fulfill({ status: 204, headers: corsHeaders, body: '' });
    }

    try {
      const headers = {};
      for (const [k, v] of Object.entries(req.headers())) {
        const lower = k.toLowerCase();
        if (lower === 'x-inchwise-referer') {
          headers.referer = v;
          continue;
        }
        if (lower === 'host' || lower === 'content-length' || lower === 'origin' || lower === 'referer') {
          continue;
        }
        headers[k] = v;
      }
      const postData = req.postDataBuffer();
      const upstreamRes = await fetch(req.url(), {
        method: req.method(),
        headers,
        body: postData && postData.length > 0 ? postData : undefined,
        redirect: 'manual',
      });
      if (upstreamRes.status >= 300 && upstreamRes.status < 400) {
        const loc = upstreamRes.headers.get('location');
        if (loc) {
          const nextUrl = new URL(loc, req.url());
          const h = nextUrl.hostname.replace(/^\[|\]$/g, '').toLowerCase();
          const isPriv = h === 'localhost' || h.endsWith('.localhost') || h === '0.0.0.0' || h === '::1'
            || h.startsWith('127.') || h.startsWith('10.') || h.startsWith('192.168.')
            || h.startsWith('169.254.') || /^172\.(1[6-9]|2\d|3[01])\./.test(h)
            || /^f[cd]/i.test(h) || /^fe[89ab]/i.test(h) || h.startsWith('::ffff:');
          if (isPriv) {
            return route.fulfill({
              status: 403,
              headers: { ...corsHeaders, 'content-type': 'application/json' },
              body: JSON.stringify({ error: { code: 'SSRF_BLOCKED_REDIRECT', message: `SSRF_BLOCKED_REDIRECT:${nextUrl.hostname}` } }),
            });
          }
        }
      }
      const buf = Buffer.from(await upstreamRes.arrayBuffer());
      const resHeaders = { ...corsHeaders };
      for (const hName of ['content-type', 'content-range', 'accept-ranges', 'content-length']) {
        const val = upstreamRes.headers.get(hName);
        if (val) resHeaders[hName] = val;
      }
      return route.fulfill({
        status: upstreamRes.status,
        headers: resHeaders,
        body: buf,
      });
    } catch (err) {
      return route.fulfill({
        status: 502,
        headers: { ...corsHeaders, 'content-type': 'application/json' },
        body: JSON.stringify({ error: { code: 'MOCK_BRIDGE_ERROR', message: String(err) } }),
      });
    }
  });
}

import { installAppMockBridge } from './app-mock-bridge.mjs';

export async function openDomainBPage(ctx, {
  route = '/',
  html = null,
  colorScheme = 'light',
  reducedMotion = false,
  viewport = { width: 1280, height: 800 },
  useMockBridge = false,
  seed = null,
  localStorage = null,
  appBridge = true,
} = {}, fn) {
  if (ctx.mode === 'app' && !ctx.appDriver?.uiUrl) {
    throw new Error('--mode app requires --ui-url for Domain B UI routes; refusing silent fallback to selfcheck HTML');
  }

  const url = ctx.mode === 'app'
    ? new URL(route, ctx.appDriver.uiUrl).href
    : null;

  return ctx.appDriver.withPage(
    { url: null, html: null, colorScheme },
    async (page, context, browser) => {
      if (viewport && (viewport.width !== 1280 || viewport.height !== 800)) {
        await page.setViewportSize(viewport);
      }
      await page.emulateMedia({
        colorScheme,
        reducedMotion: reducedMotion ? 'reduce' : 'no-preference',
      });
      if ((useMockBridge || (ctx.mode === 'app' && appBridge !== false)) && ctx.mocks?.baseUrls) {
        await installMockCorsBridge(page, ctx.mocks.baseUrls);
      }
      if (ctx.mode === 'app' && appBridge !== false) {
        await installAppMockBridge(page, {
          seed: seed || {},
          baseUrls: ctx.mocks?.baseUrls || {},
          localStorage: localStorage || null,
        });
      }
      if (url) {
        await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 15000 });
        await page.waitForSelector('#root > *', { timeout: 10000 });
        await page.waitForTimeout(120);
      } else if (ctx.mode !== 'app' && html) {
        await page.setContent(html, { waitUntil: 'domcontentloaded' });
      }
      return await fn(page, context, browser);
    },
  );
}

export async function auditSketchbookPage(page, {
  theme = 'light',
  checkBackdrop = true,
  checkOverlap = true,
  allowedPrimaryMax = 1,
  requireTabular = true,
} = {}) {
  const metrics = await page.evaluate(({ checkBackdropOpt, checkOverlapOpt }) => {
    const CANVAS_WHITE = { r: 255, g: 255, b: 255, a: 1 };
    const colorCanvas = document.createElement('canvas');
    colorCanvas.width = 1;
    colorCanvas.height = 1;
    const colorCtx = colorCanvas.getContext('2d');

    const parseColor = (raw) => {
      if (!raw || typeof raw !== 'string') return null;
      const s = raw.trim();
      if (s.toLowerCase() === 'transparent') return { r: 0, g: 0, b: 0, a: 0 };
      const rgbaMatch = s.match(/^rgba?\(\s*([\d.]+)\s*[,\s]\s*([\d.]+)\s*[,\s]\s*([\d.]+)(?:\s*[,/]\s*([\d.]+%?))?\s*\)$/i);
      if (rgbaMatch) {
        let a = 1;
        if (rgbaMatch[4] !== undefined) {
          a = rgbaMatch[4].endsWith('%') ? Number(rgbaMatch[4].slice(0, -1)) / 100 : Number(rgbaMatch[4]);
        }
        return {
          r: Number(rgbaMatch[1]),
          g: Number(rgbaMatch[2]),
          b: Number(rgbaMatch[3]),
          a: Math.max(0, Math.min(1, a)),
        };
      }
      if (!colorCtx) return null;
      colorCtx.clearRect(0, 0, 1, 1);
      colorCtx.fillStyle = 'rgba(0, 0, 0, 0)';
      colorCtx.fillStyle = s;
      colorCtx.fillRect(0, 0, 1, 1);
      const px = colorCtx.getImageData(0, 0, 1, 1).data;
      return { r: px[0], g: px[1], b: px[2], a: px[3] / 255 };
    };

    const compositeOver = (fg, bg) => {
      const fa = Math.max(0, Math.min(1, fg?.a ?? 1));
      const ba = Math.max(0, Math.min(1, bg?.a ?? 1));
      const outA = fa + ba * (1 - fa);
      if (outA === 0) return { r: 0, g: 0, b: 0, a: 0 };
      return {
        r: (fg.r * fa + bg.r * ba * (1 - fa)) / outA,
        g: (fg.g * fa + bg.g * ba * (1 - fa)) / outA,
        b: (fg.b * fa + bg.b * ba * (1 - fa)) / outA,
        a: outA,
      };
    };

    const relLum = ({ r, g, b }) => {
      const ch = (v) => {
        const s = v / 255;
        return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
      };
      return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b);
    };

    const contrastRatio = (fg, bg) => {
      const l1 = relLum(fg);
      const l2 = relLum(bg);
      return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
    };

    const toCssRgb = (c) => `rgb(${Math.round(c.r)}, ${Math.round(c.g)}, ${Math.round(c.b)})`;

    const docEl = document.documentElement;
    const body = document.body;
    const rootCandidates = [
      document.querySelector('[data-sketch-root]'),
      document.querySelector('.tray-shell'),
      document.getElementById('root'),
      document.getElementById('app'),
      document.querySelector('main'),
    ].filter(Boolean);

    const htmlBg = parseColor(getComputedStyle(docEl).backgroundColor) || { r: 0, g: 0, b: 0, a: 0 };
    const bodyBg = body ? (parseColor(getComputedStyle(body).backgroundColor) || { r: 0, g: 0, b: 0, a: 0 }) : { r: 0, g: 0, b: 0, a: 0 };
    let effectivePageBg = compositeOver(bodyBg, compositeOver(htmlBg, CANVAS_WHITE));

    let effectiveRootEl = null;
    for (const container of rootCandidates) {
      const rect = container.getBoundingClientRect();
      const fillsViewport = rect.width >= window.innerWidth * 0.85 && rect.height >= window.innerHeight * 0.85;
      if (fillsViewport || container.hasAttribute('data-sketch-root')) {
        const c = parseColor(getComputedStyle(container).backgroundColor);
        if (c && c.a > 0) {
          effectivePageBg = compositeOver(c, effectivePageBg);
          effectiveRootEl = container;
          break;
        }
        if (!effectiveRootEl) effectiveRootEl = container;
      }
    }

    const fgSourceEl = (effectiveRootEl && parseColor(getComputedStyle(effectiveRootEl).color))
      ? effectiveRootEl
      : (body || docEl);
    const bodyFgRaw = parseColor(getComputedStyle(body || docEl).color);
    const rootFgRaw = effectiveRootEl ? parseColor(getComputedStyle(effectiveRootEl).color) : null;
    const effectiveFg = compositeOver(
      (rootFgRaw && getComputedStyle(body || docEl).color === 'rgb(0, 0, 0)') ? rootFgRaw : (rootFgRaw || bodyFgRaw || { r: 0, g: 0, b: 0, a: 1 }),
      effectivePageBg,
    );

    const resolveElementBackground = (el) => {
      const chain = [];
      let cur = el;
      let touchesRoot = false;
      while (cur) {
        if (cur === effectiveRootEl) touchesRoot = true;
        chain.push(cur);
        cur = cur.parentElement;
      }
      // If a portal is mounted directly under <body> (sibling of #root), start from effectivePageBg
      // and skip <html>/<body> in the ancestor loop so translucent html/body backgrounds are not composited twice.
      const isBodyPortal = !touchesRoot && Boolean(effectiveRootEl);
      let bg = isBodyPortal ? effectivePageBg : CANVAS_WHITE;
      for (let i = chain.length - 1; i >= 0; i -= 1) {
        const node = chain[i];
        if (isBodyPortal && (node === docEl || node === body)) {
          continue;
        }
        const c = parseColor(getComputedStyle(node).backgroundColor);
        if (c && c.a > 0) {
          bg = compositeOver(c, bg);
        }
      }
      return bg;
    };

    const textSelector = 'h1, h2, h3, h4, p, span, div, dt, dd, strong, em, small, code, a, button, label, li, td, th, [data-stat], .stat-value, .muted, [role="option"], [role="menuitem"]';
    const textEls = Array.from(document.querySelectorAll(textSelector));
    const lowContrastElements = [];
    for (const el of textEls) {
      const hasDirectText = Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent.trim().length > 0);
      if (!hasDirectText) continue;
      if (el.closest('[aria-hidden="true"]') || el.hasAttribute('disabled')) continue;
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity) === 0) continue;
      const rect = el.getBoundingClientRect();
      if (rect.width === 0 || rect.height === 0) continue;

      const elBg = resolveElementBackground(el);
      const parsedFg = parseColor(cs.color);
      if (!parsedFg) continue;
      const elFg = compositeOver(parsedFg, elBg);
      const ratio = contrastRatio(elFg, elBg);
      const fontSize = parseFloat(cs.fontSize) || 14;
      const fontWeight = parseInt(cs.fontWeight, 10) || 400;
      const isLargeText = fontSize >= 24 || (fontSize >= 18.66 && fontWeight >= 700);
      const minRatio = isLargeText ? 3.0 : 4.5;
      if (ratio < minRatio) {
        lowContrastElements.push({
          tag: el.tagName,
          text: el.textContent?.trim().slice(0, 40),
          ratio: Number(ratio.toFixed(2)),
          minRatio,
          fg: toCssRgb(elFg),
          bg: toCssRgb(elBg),
        });
      }
    }

    const statEls = Array.from(document.querySelectorAll('[data-stat], .stat-value, .tabular-nums, [data-testid*="metric"], [data-testid*="total"], [data-testid*="delta"]'))
      .filter((el) => {
        if (el.matches('.wb-metric-grid')) return false;
        if (el.matches('[data-stat], .stat-value, .tabular-nums')) return true;
        const hasDirectNumericText = Array.from(el.childNodes).some(
          (n) => n.nodeType === Node.TEXT_NODE && /\d/.test(n.textContent || ''),
        );
        return hasDirectNumericText;
      });
    const badTabular = statEls
      .filter((el) => {
        const cs = getComputedStyle(el);
        return cs.display !== 'none' && !cs.fontVariantNumeric.includes('tabular-nums');
      })
      .map((el) => el.textContent?.trim() || el.tagName);

    const interactiveEls = Array.from(document.querySelectorAll('button, a, [role="button"], [role="tab"], input:not([type="hidden"]), select'));
    const smallTargets = [];
    const clippedElements = [];
    const clippedSeen = new Set();

    const checkClipped = (el, cs) => {
      if (clippedSeen.has(el)) return;
      clippedSeen.add(el);
      if (el.clientWidth <= 0) return;
      const isStat = el.matches('[data-stat], .stat-value');
      const intentionalEllipsis = !isStat
        && cs.textOverflow === 'ellipsis'
        && (el.hasAttribute('title')
          || el.hasAttribute('aria-label')
          || el.closest('[title]')?.getAttribute('title') === (el.textContent?.trim() || ''));
      if (el.scrollWidth > el.clientWidth + 2 && !intentionalEllipsis) {
        clippedElements.push({
          tag: el.tagName,
          text: el.textContent?.trim().slice(0, 30),
          sw: el.scrollWidth,
          cw: el.clientWidth,
        });
      }
    };

    for (const el of interactiveEls) {
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden') continue;
      const rect = el.getBoundingClientRect();
      if (rect.width === 0 && rect.height === 0) continue;
      if (rect.height < 24 || rect.width < 24) {
        smallTargets.push({
          tag: el.tagName,
          text: el.textContent?.trim().slice(0, 30),
          w: Number(rect.width.toFixed(1)),
          h: Number(rect.height.toFixed(1)),
        });
      }
      checkClipped(el, cs);
    }

    for (const el of textEls) {
      if (el.closest('[aria-hidden="true"]') || el.hasAttribute('disabled')) continue;
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity) === 0) continue;
      const hasDirectText = Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent.trim().length > 0);
      const isTextLeafOrStat = hasDirectText || el.matches('[data-stat], .stat-value, h1, h2, h3, h4, p, label, dt, dd, strong');
      if (!isTextLeafOrStat) continue;
      checkClipped(el, cs);
    }

    const bordered = Array.from(document.querySelectorAll('[data-card], .sketch-card, .card')).filter((el) => {
      const cs = getComputedStyle(el);
      return (
        cs.display !== 'none'
        && parseFloat(cs.borderTopWidth) > 0
        && cs.borderTopColor !== 'rgba(0, 0, 0, 0)'
        && cs.borderTopColor !== 'transparent'
      );
    });
    let borderedContainerNesting = 0;
    for (const el of bordered) {
      if (bordered.some((other) => other !== el && other.contains(el))) {
        borderedContainerNesting += 1;
      }
    }

    const primaryButtons = Array.from(document.querySelectorAll('[data-primary="true"], .btn-primary')).filter((el) => {
      const cs = getComputedStyle(el);
      const r = el.getBoundingClientRect();
      return cs.display !== 'none' && cs.visibility !== 'hidden' && r.width > 0 && r.height > 0;
    }).length;

    const overlaps = [];
    if (checkOverlapOpt) {
      const portalCandidates = Array.from(
        document.querySelectorAll('[data-portal-modal="true"], [role="dialog"], [aria-modal="true"]'),
      ).filter((el) => {
        if (el.hasAttribute('hidden')) return false;
        const cs = getComputedStyle(el);
        const r = el.getBoundingClientRect();
        return cs.display !== 'none' && cs.visibility !== 'hidden' && parseFloat(cs.opacity) > 0 && r.width > 0 && r.height > 0;
      });
      const activePortal = portalCandidates[0] || null;
      const scopeRoot = activePortal || document.body;
      const overlapSelector = 'h1, h2, h3, h4, p, span, div, dt, dd, strong, li, button, a, label, header, nav, [data-stat], [data-card], .sketch-card, [role="tab"]';
      const candidates = Array.from(scopeRoot.querySelectorAll(overlapSelector))
        .filter((el) => {
          if (el.closest('[aria-hidden="true"]')) return false;
          if (el.matches('[data-sketch-backdrop], .page-backdrop, [data-tray-dots]')) return false;
          const cs = getComputedStyle(el);
          if (cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity) === 0) return false;
          if (cs.pointerEvents === 'none') return false;
          const r = el.getBoundingClientRect();
          if (r.width < 4 || r.height < 4) return false;
          const hasLeafText = Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent.trim().length > 0);
          const isModalBackdrop = (el.matches('[data-portal-modal="true"]') || (cs.position === 'fixed' && Boolean(el.querySelector('[role="dialog"], [aria-modal="true"]'))))
            && !hasLeafText;
          if (isModalBackdrop) return false;
          if (el.tagName === 'BUTTON' || el.tagName === 'A' || el.matches('[data-card], .sketch-card')) return true;
          if ((el.tagName === 'HEADER' || el.tagName === 'NAV') && (hasLeafText || cs.position === 'fixed' || cs.position === 'sticky')) {
            return true;
          }
          return hasLeafText;
        });

      const getVisibleRect = (el) => {
        const r = el.getBoundingClientRect();
        const cs = getComputedStyle(el);
        let left = r.left;
        let top = r.top;
        let right = r.right;
        let bottom = r.bottom;
        if (cs.position !== 'fixed') {
          let cur = el.parentElement;
          while (cur && cur !== document.body) {
            const pcs = getComputedStyle(cur);
            const ox = pcs.overflowX;
            const oy = pcs.overflowY;
            if (ox === 'auto' || ox === 'scroll' || ox === 'hidden' || oy === 'auto' || oy === 'scroll' || oy === 'hidden') {
              const pr = cur.getBoundingClientRect();
              left = Math.max(left, pr.left);
              top = Math.max(top, pr.top);
              right = Math.min(right, pr.right);
              bottom = Math.min(bottom, pr.bottom);
            }
            cur = cur.parentElement;
          }
        }
        return { left, top, right, bottom, width: Math.max(0, right - left), height: Math.max(0, bottom - top) };
      };

      const candidateRects = candidates.map((el) => ({ el, r: getVisibleRect(el) })).filter((item) => item.r.width >= 4 && item.r.height >= 4);

      for (let i = 0; i < candidateRects.length; i += 1) {
        const { el: a, r: ra } = candidateRects[i];
        for (let j = i + 1; j < candidateRects.length; j += 1) {
          const { el: b, r: rb } = candidateRects[j];
          if (a.contains(b) || b.contains(a)) continue;
          const ix = Math.max(0, Math.min(ra.right, rb.right) - Math.max(ra.left, rb.left));
          const iy = Math.max(0, Math.min(ra.bottom, rb.bottom) - Math.max(ra.top, rb.top));
          if (ix > 2 && iy > 2 && ix * iy > 8) {
            overlaps.push({
              a: a.textContent?.trim().slice(0, 24) || a.tagName,
              b: b.textContent?.trim().slice(0, 24) || b.tagName,
              ix: Number(ix.toFixed(1)),
              iy: Number(iy.toFixed(1)),
            });
          }
        }
      }
    }

    let backdropOk = true;
    let backdropInfo = null;
    if (checkBackdropOpt) {
      const backdropEl = document.querySelector('[data-sketch-backdrop], .page-backdrop');
      if (!backdropEl) {
        backdropOk = false;
        backdropInfo = 'missing [data-sketch-backdrop]';
      } else {
        const bcs = getComputedStyle(backdropEl);
        const brect = backdropEl.getBoundingClientRect();
        const isVisible = bcs.display !== 'none'
          && bcs.visibility !== 'hidden'
          && parseFloat(bcs.opacity) > 0
          && brect.width > 0
          && brect.height > 0;
        const gridChild = backdropEl.querySelector('.sketch-backdrop-grid');
        const dotsChild = backdropEl.querySelector('.sketch-backdrop-dots');
        const gridCs = gridChild ? getComputedStyle(gridChild) : null;
        const dotsCs = dotsChild ? getComputedStyle(dotsChild) : null;
        const hasChildLayers = Boolean(
          gridCs && dotsCs
          && gridCs.backgroundImage && gridCs.backgroundImage !== 'none'
          && (gridCs.backgroundSize || '').includes('24px')
          && dotsCs.backgroundImage && dotsCs.backgroundImage !== 'none'
          && (dotsCs.backgroundSize || '').includes('16px'),
        );
        const hasCssBg = Boolean(bcs.backgroundImage && bcs.backgroundImage !== 'none') || hasChildLayers;
        const bgSize = bcs.backgroundSize || '';
        const cssHasSteps = (hasCssBg && bgSize.includes('24px') && bgSize.includes('16px')) || hasChildLayers;
        const svgEl = backdropEl.querySelector('svg');
        const svgVisible = svgEl ? (() => {
          const scs = getComputedStyle(svgEl);
          const sr = svgEl.getBoundingClientRect();
          return scs.display !== 'none' && scs.visibility !== 'hidden' && parseFloat(scs.opacity) > 0 && sr.width > 0 && sr.height > 0;
        })() : false;
        const hasGridPattern = Boolean(backdropEl.querySelector('pattern[width="24"][height="24"]'));
        const hasDotPattern = Boolean(backdropEl.querySelector('pattern[width="16"][height="16"]'));
        const hasSvgPattern = svgVisible && hasGridPattern && hasDotPattern;
        const canvasEl = backdropEl.querySelector('canvas');
        const hasCanvasPattern = canvasEl ? (() => {
          const ccs = getComputedStyle(canvasEl);
          const cr = canvasEl.getBoundingClientRect();
          return ccs.display !== 'none' && ccs.visibility !== 'hidden' && cr.width > 0 && cr.height > 0;
        })() : false;
        const gridAttr = Number(backdropEl.getAttribute('data-grid-step') || 0);
        const dotAttr = Number(backdropEl.getAttribute('data-dot-step') || 0);
        const hasVisualPattern = cssHasSteps || hasSvgPattern || hasCanvasPattern || (hasCssBg && gridAttr === 24 && dotAttr === 16);
        backdropOk = isVisible && hasVisualPattern;
        backdropInfo = {
          isVisible,
          width: Math.round(brect.width),
          height: Math.round(brect.height),
          hasCssBg,
          bgSize,
          hasSvgPattern,
          hasCanvasPattern,
          gridAttr,
          dotAttr,
        };
      }
    }

    return {
      bgColor: toCssRgb(effectivePageBg),
      fgColor: toCssRgb(effectiveFg),
      bgLum: relLum(effectivePageBg),
      contrast: contrastRatio(effectiveFg, effectivePageBg),
      horizontalOverflow: docEl.scrollWidth > docEl.clientWidth + 1,
      scrollWidth: docEl.scrollWidth,
      clientWidth: docEl.clientWidth,
      lowContrastElements,
      badTabular,
      smallTargets,
      clippedElements,
      borderedContainerNesting,
      primaryButtons,
      overlaps,
      backdropOk,
      backdropInfo,
      statCount: statEls.length,
    };
  }, { checkBackdropOpt: checkBackdrop, checkOverlapOpt: checkOverlap });

  if (theme === 'light') {
    assert.ok(metrics.bgLum >= 0.85, `Light background luminance ${metrics.bgLum.toFixed(3)} < 0.85 (${metrics.bgColor})`);
  } else {
    assert.ok(metrics.bgLum <= 0.12, `Dark background luminance ${metrics.bgLum.toFixed(3)} > 0.12 (${metrics.bgColor})`);
  }
  assert.ok(metrics.contrast >= 4.5, `Root contrast ${metrics.contrast.toFixed(2)} < 4.5:1`);
  assert.deepEqual(metrics.lowContrastElements, [], `Low contrast elements: ${JSON.stringify(metrics.lowContrastElements)}`);
  assert.equal(metrics.horizontalOverflow, false, `Horizontal overflow: ${metrics.scrollWidth} > ${metrics.clientWidth}`);
  if (requireTabular) {
    assert.deepEqual(metrics.badTabular, [], `Missing tabular-nums: ${metrics.badTabular.join(', ')}`);
  }
  assert.deepEqual(metrics.smallTargets, [], `Hit targets < 24px: ${JSON.stringify(metrics.smallTargets)}`);
  assert.deepEqual(metrics.clippedElements, [], `Clipped elements: ${JSON.stringify(metrics.clippedElements)}`);
  assert.equal(metrics.borderedContainerNesting, 0, `Nested bordered containers: ${metrics.borderedContainerNesting}`);
  assert.ok(metrics.primaryButtons <= allowedPrimaryMax, `Primary buttons ${metrics.primaryButtons} > ${allowedPrimaryMax}`);
  if (checkOverlap) {
    assert.deepEqual(metrics.overlaps, [], `Overlapping elements: ${JSON.stringify(metrics.overlaps)}`);
  }
  if (checkBackdrop) {
    assert.equal(metrics.backdropOk, true, `Sketchbook 24px grid + 16px dot backdrop missing/invalid: ${JSON.stringify(metrics.backdropInfo)}`);
  }
  return metrics;
}

export async function verifyEmptyStateArts(page, expectedIds = ['review', 'works', 'day', 'fetching', 'allDone'], { reducedMotion = false } = {}) {
  const results = await page.evaluate(({ ids, expectReduced }) => {
    const out = [];
    for (const id of ids) {
      const host = document.querySelector(`[data-empty-art="${id}"]`);
      if (!host) {
        out.push({ id, found: false });
        continue;
      }
      const svg = host.querySelector('svg');
      const strokes = svg ? Array.from(svg.querySelectorAll('path, circle, rect, line, polyline, polygon')) : [];
      const roundedCount = strokes.filter((el) => {
        const cap = el.getAttribute('stroke-linecap') || getComputedStyle(el).strokeLinecap;
        return cap === 'round';
      }).length;
      const seedDot = svg ? svg.querySelector('[data-seed-dot]') : null;
      const animEls = Array.from(host.querySelectorAll('[data-idle-anim], svg, path, circle'));
      const activeAnimations = animEls.filter((el) => {
        const cs = getComputedStyle(el);
        const name = cs.animationName || 'none';
        const dur = parseFloat(cs.animationDuration || '0');
        return name !== 'none' && dur > 0 && cs.animationPlayState !== 'paused';
      }).length;
      const ariaLabel = host.getAttribute('aria-label') || svg?.getAttribute('aria-label') || '';
      out.push({
        id,
        found: true,
        hasSvg: Boolean(svg),
        strokeCount: strokes.length,
        roundedCount,
        hasSeedDot: Boolean(seedDot),
        activeAnimations,
        reducedAttr: host.getAttribute('data-reduced-motion'),
        ariaLabel,
        expectReduced,
      });
    }
    return out;
  }, { ids: expectedIds, expectReduced: reducedMotion });

  for (const item of results) {
    assert.equal(item.found, true, `Empty-state art missing: ${item.id}`);
    assert.equal(item.hasSvg, true, `Empty-state art ${item.id} must render an <svg>`);
    assert.ok(item.roundedCount > 0, `Empty-state art ${item.id} must have rounded SVG strokes`);
    assert.equal(item.hasSeedDot, true, `Empty-state art ${item.id} must include warm [data-seed-dot]`);
    assert.ok(item.ariaLabel.length > 0, `Empty-state art ${item.id} must expose accessible label`);
    if (reducedMotion) {
      assert.equal(item.activeAnimations, 0, `Empty-state art ${item.id} still animating under prefers-reduced-motion: reduce`);
    }
  }
  return results;
}

export async function verifyTrayCardPage(page, { theme = 'light', maxWidth = 360 } = {}) {
  const firstPaint = await page.evaluate(() => {
    const shell = document.querySelector('.tray-shell');
    const card = document.querySelector('[data-testid="tray-card"], [data-testid="tray-card-root"]');
    const surface = shell || card;
    const rawDocBg = window.__firstPaintBg || getComputedStyle(document.documentElement).backgroundColor;
    const isTransparent = !rawDocBg || rawDocBg === 'rgba(0, 0, 0, 0)' || rawDocBg === 'transparent';
    const fp = isTransparent && surface ? getComputedStyle(surface).backgroundColor : rawDocBg;
    const rect = card ? card.getBoundingClientRect() : null;
    const cs = surface ? getComputedStyle(surface) : null;
    const dotGrid = document.querySelector('[data-tray-dots], .tray-dot-band');
    const sparklines = document.querySelectorAll('[data-sparkline] svg, svg[data-sparkline], [data-testid="tray-sparkline-svg"]').length;
    return {
      firstPaintBg: fp,
      cardFound: Boolean(card),
      cardWidth: rect ? rect.width : 0,
      cardHeight: rect ? rect.height : 0,
      borderWidth: cs ? parseFloat(cs.borderTopWidth) : 0,
      borderRadius: cs ? parseFloat(cs.borderTopLeftRadius) : 0,
      hasDotGrid: Boolean(dotGrid),
      sparklines,
    };
  });

  assert.equal(firstPaint.cardFound, true, 'Missing [data-testid="tray-card"]');
  assert.ok(firstPaint.cardWidth > 0 && firstPaint.cardWidth <= maxWidth, `tray-card width ${firstPaint.cardWidth} out of bounds (<= ${maxWidth})`);
  assert.ok(firstPaint.borderWidth >= 0.5 && firstPaint.borderWidth <= 2.5, `tray-card hairline border missing (${firstPaint.borderWidth})`);
  assert.equal(firstPaint.hasDotGrid, true, 'tray-card dot-grid backdrop missing');

  const fpColor = parseCssColor(firstPaint.firstPaintBg) || await normalizeCssColorInPage(page, firstPaint.firstPaintBg);
  assert.ok(fpColor, `Unable to parse firstPaintBg: ${firstPaint.firstPaintBg}`);
  const fpAlpha = Number.isFinite(fpColor.a) ? fpColor.a : 1;
  assert.ok(
    fpAlpha >= 0.95,
    `${theme} tray-card first-paint surface must be opaque (alpha=${fpAlpha.toFixed(3)}, bg=${firstPaint.firstPaintBg})`,
  );
  const fpLum = computeRelativeLuminance(fpColor);
  if (theme === 'dark') {
    assert.ok(fpLum <= 0.12, `Dark tray-card first-paint white flash detected! lum=${fpLum.toFixed(3)} (${firstPaint.firstPaintBg})`);
  } else {
    assert.ok(fpLum >= 0.85, `Light tray-card first-paint luminance ${fpLum.toFixed(3)} < 0.85`);
  }

  const audit = await auditSketchbookPage(page, {
    theme,
    checkBackdrop: false,
    checkOverlap: true,
    allowedPrimaryMax: 1,
    requireTabular: true,
  });

  return { ...firstPaint, fpLum, audit };
}

export function buildEmptyArtSvg(artId) {
  const paths = {
    review: `<path d="M24 72 C48 26, 92 26, 116 72" stroke="currentColor" stroke-width="2" stroke-linecap="round" fill="none"/><path d="M36 74 L104 74" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-dasharray="4 4"/>`,
    works: `<rect x="30" y="24" width="80" height="54" rx="8" stroke="currentColor" stroke-width="2" stroke-linecap="round" fill="none"/><path d="M62 42 L84 51 L62 60 Z" stroke="currentColor" stroke-width="2" stroke-linejoin="round" stroke-linecap="round" fill="none"/>`,
    day: `<rect x="28" y="24" width="84" height="56" rx="8" stroke="currentColor" stroke-width="2" stroke-linecap="round" fill="none"/><path d="M28 40 L112 40 M50 18 L50 28 M90 18 L90 28" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>`,
    fetching: `<circle cx="70" cy="50" r="24" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-dasharray="10 6" fill="none" data-idle-anim="spin"/><path d="M70 34 L70 50 L82 56" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>`,
    allDone: `<circle cx="70" cy="50" r="24" stroke="currentColor" stroke-width="2" stroke-linecap="round" fill="none"/><path d="M58 50 L66 59 L84 41" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/>`,
  };
  const body = paths[artId] || paths.review;
  return `<svg viewBox="0 0 140 100" width="140" height="100" role="img" aria-label="empty-${artId}">${body}<circle data-seed-dot="true" cx="70" cy="20" r="3" fill="var(--brand-coral)"/></svg>`;
}

export function buildSketchbookCss() {
  const L = DOMAIN_B_TOKENS.light;
  const D = DOMAIN_B_TOKENS.dark;
  return `
    :root {
      color-scheme: light dark;
      --paper: ${L.paper};
      --sidebar-paper: ${L.sidebarPaper};
      --card-paper: ${L.cardPaper};
      --subtle-paper: ${L.subtlePaper};
      --ink: ${L.ink};
      --ink-muted: ${L.inkMuted};
      --ink-border: ${L.inkBorder};
      --ink-strong: ${L.inkStrongBorder};
      --brand-blue: ${L.brandBlue};
      --brand-coral: ${L.brandCoral};
      --primary-fill: ${L.ink};
      --primary-ink: #FFFFFF;
      --grid-line: rgba(26, 26, 29, 0.048);
      --dot-color: rgba(26, 26, 29, 0.16);
    }
    [data-sketch-theme="dark"] {
      --paper: ${D.paper};
      --sidebar-paper: ${D.sidebarPaper};
      --card-paper: ${D.cardPaper};
      --subtle-paper: ${D.subtlePaper};
      --ink: ${D.ink};
      --ink-muted: ${D.inkMuted};
      --ink-border: ${D.inkBorder};
      --ink-strong: ${D.inkStrongBorder};
      --brand-blue: ${D.brandBlue};
      --brand-coral: ${D.brandCoral};
      --primary-fill: ${D.ink};
      --primary-ink: #151518;
      --grid-line: rgba(241, 240, 235, 0.045);
      --dot-color: rgba(241, 240, 235, 0.28);
    }
    @media (prefers-color-scheme: dark) {
      :root:not([data-sketch-theme="light"]) {
        --paper: ${D.paper};
        --sidebar-paper: ${D.sidebarPaper};
        --card-paper: ${D.cardPaper};
        --subtle-paper: ${D.subtlePaper};
        --ink: ${D.ink};
        --ink-muted: ${D.inkMuted};
        --ink-border: ${D.inkBorder};
        --ink-strong: ${D.inkStrongBorder};
        --brand-blue: ${D.brandBlue};
        --brand-coral: ${D.brandCoral};
        --primary-fill: ${D.ink};
        --primary-ink: #151518;
        --grid-line: rgba(241, 240, 235, 0.045);
        --dot-color: rgba(241, 240, 235, 0.28);
      }
    }
    *, *::before, *::after { box-sizing: border-box; }
    [hidden] { display: none !important; }
    html, body {
      margin: 0;
      padding: 0;
      min-height: 100vh;
      background-color: var(--paper);
      color: var(--ink);
      font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Segoe UI", sans-serif;
      font-size: 14px;
      line-height: 1.5;
    }
    .app-shell {
      display: grid;
      grid-template-columns: 220px 1fr;
      min-height: 100vh;
      position: relative;
    }
    @media (max-width: 980px) {
      .app-shell { grid-template-columns: 180px 1fr; }
    }
    .sidebar {
      background-color: var(--sidebar-paper);
      border-right: 1px solid var(--ink-border);
      padding: 16px 12px;
      display: flex;
      flex-direction: column;
      gap: 8px;
    }
    .main-stage {
      position: relative;
      padding: 24px;
      background-color: var(--paper);
      min-width: 0;
    }
    .page-backdrop {
      position: absolute;
      inset: 0 0 auto 0;
      height: 420px;
      pointer-events: none;
      background-image:
        linear-gradient(to right, var(--grid-line) 1px, transparent 1px),
        linear-gradient(to bottom, var(--grid-line) 1px, transparent 1px),
        radial-gradient(circle, var(--dot-color) 0.85px, transparent 0.85px);
      background-size: 24px 24px, 24px 24px, 16px 16px;
      mask-image: linear-gradient(to bottom, rgba(0,0,0,1), rgba(0,0,0,0));
    }
    .content-layer {
      position: relative;
      z-index: 1;
      display: flex;
      flex-direction: column;
      gap: 16px;
    }
    .sketch-card {
      background-color: var(--card-paper);
      border: 1px solid var(--ink-border);
      border-radius: 10px;
      padding: 16px;
    }
    .muted { color: var(--ink-muted); }
    .tabular-nums, [data-stat] { font-variant-numeric: tabular-nums; }
    button, [role="button"], [role="tab"], input:not([type="hidden"]), select, a {
      min-height: 28px;
      min-width: 28px;
      font: inherit;
    }
    button, .btn {
      padding: 6px 12px;
      border-radius: 6px;
      border: 1px solid var(--ink-border);
      background-color: var(--card-paper);
      color: var(--ink);
      cursor: pointer;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      gap: 6px;
      white-space: nowrap;
    }
    button:disabled { opacity: 0.45; cursor: not-allowed; }
    .btn-primary, [data-primary="true"] {
      background-color: var(--primary-fill);
      color: var(--primary-ink);
      border-color: var(--primary-fill);
      font-weight: 600;
    }
    .chip {
      min-height: 26px;
      min-width: 32px;
      padding: 3px 10px;
      border-radius: 999px;
      font-size: 12px;
    }
    .chip.active {
      background-color: var(--subtle-paper);
      border-color: var(--ink-strong);
      font-weight: 600;
    }
    .grid-cards {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(190px, 1fr));
      gap: 12px;
    }
    @keyframes spinLoop {
      from { transform: rotate(0deg); }
      to { transform: rotate(360deg); }
    }
    [data-idle-anim="spin"] {
      transform-origin: 70px 50px;
      animation: spinLoop 2.4s linear infinite;
    }
    @media (prefers-reduced-motion: reduce) {
      [data-idle-anim="spin"] {
        animation: none !important;
      }
    }
    .portal-overlay {
      position: fixed;
      inset: 0;
      background-color: rgba(0, 0, 0, 0.35);
      display: flex;
      align-items: center;
      justify-content: center;
      z-index: 50;
      padding: 16px;
    }
    .portal-dialog {
      width: min(640px, 100%);
      max-height: 90vh;
      overflow-y: auto;
      background-color: var(--card-paper);
      color: var(--ink);
      border: 1px solid var(--ink-strong);
      border-radius: 12px;
      padding: 20px;
    }
    .row-flex {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      gap: 8px;
    }
    .field {
      display: flex;
      flex-direction: column;
      gap: 4px;
      margin-bottom: 10px;
    }
    .field input, .field select, .field textarea {
      padding: 6px 10px;
      border-radius: 6px;
      border: 1px solid var(--ink-border);
      background-color: var(--paper);
      color: var(--ink);
    }
  `;
}

// ============================================================================
// FI-16: Native Adaptive Icons & Anti-Flicker Helpers
// ============================================================================

const PNG_SIG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

export function parsePng(buf, { requireSquare = false } = {}) {
  assert.ok(Buffer.isBuffer(buf), 'parsePng expects a Buffer');
  assert.ok(buf.length >= 33, `PNG truncated (${buf.length} bytes < 33)`);
  assert.equal(buf.subarray(0, 8).equals(PNG_SIG), true, 'Invalid PNG signature');

  let offset = 8;
  let ihdr = null;
  let hasIdat = false;
  let hasIend = false;
  const chunks = [];

  while (offset < buf.length) {
    assert.ok(offset + 8 <= buf.length, `Truncated PNG chunk header at ${offset}`);
    const length = buf.readUInt32BE(offset);
    const type = buf.subarray(offset + 4, offset + 8).toString('ascii');
    const dataStart = offset + 8;
    const dataEnd = dataStart + length;
    const crcEnd = dataEnd + 4;
    assert.ok(crcEnd <= buf.length, `Truncated PNG chunk ${type} at ${offset} (need ${crcEnd}, have ${buf.length})`);

    const data = buf.subarray(dataStart, dataEnd);
    chunks.push({ type, length });

    if (type === 'IHDR') {
      assert.equal(length, 13, `Invalid IHDR length ${length}`);
      const width = data.readUInt32BE(0);
      const height = data.readUInt32BE(4);
      const bitDepth = data.readUInt8(8);
      const colorType = data.readUInt8(9);
      const compression = data.readUInt8(10);
      const filter = data.readUInt8(11);
      const interlace = data.readUInt8(12);
      assert.ok(width > 0 && height > 0, `Invalid PNG dimensions ${width}x${height}`);
      if (requireSquare) {
        assert.equal(width, height, `Non-square PNG rejected (${width}x${height})`);
      }
      ihdr = { width, height, bitDepth, colorType, compression, filter, interlace };
    } else if (type === 'IDAT') {
      assert.ok(length > 0, 'Invalid PNG IDAT chunk with 0-byte payload');
      hasIdat = true;
    } else if (type === 'IEND') {
      hasIend = true;
      break;
    }
    offset = crcEnd;
  }

  assert.ok(ihdr, 'PNG missing IHDR chunk');
  assert.equal(hasIdat, true, 'PNG missing IDAT chunk');
  assert.equal(hasIend, true, 'PNG missing IEND chunk');
  return { ...ihdr, chunks, byteLength: buf.length };
}

export function validateSquareIconPng(buf) {
  return parsePng(buf, { requireSquare: true });
}

export function parseIcns(buf) {
  assert.ok(Buffer.isBuffer(buf), 'parseIcns expects a Buffer');
  assert.ok(buf.length >= 8, `ICNS truncated (${buf.length} bytes < 8)`);
  const magic = buf.subarray(0, 4).toString('ascii');
  assert.equal(magic, 'icns', `Invalid ICNS magic: ${magic}`);
  const totalLength = buf.readUInt32BE(4);
  assert.equal(totalLength, buf.length, `ICNS totalLength (${totalLength}) != file length (${buf.length})`);

  let offset = 8;
  const chunks = [];
  while (offset < buf.length) {
    assert.ok(offset + 8 <= buf.length, `Truncated ICNS chunk header at ${offset}`);
    const type = buf.subarray(offset, offset + 4).toString('ascii');
    const length = buf.readUInt32BE(offset + 4);
    assert.ok(length >= 8, `Invalid ICNS chunk ${type} length ${length}`);
    assert.ok(offset + length <= buf.length, `Truncated ICNS chunk ${type} (${offset + length} > ${buf.length})`);
    chunks.push({ type, length, payloadLength: length - 8 });
    offset += length;
  }

  assert.ok(chunks.length > 0, 'ICNS contains zero chunks');
  return {
    magic,
    totalLength,
    chunks,
    chunkTypes: chunks.map((c) => c.type),
  };
}

export function parseIco(buf) {
  assert.ok(Buffer.isBuffer(buf), 'parseIco expects a Buffer');
  assert.ok(buf.length >= 6, `ICO header truncated (${buf.length} bytes < 6)`);
  const reserved = buf.readUInt16LE(0);
  const type = buf.readUInt16LE(2);
  const count = buf.readUInt16LE(4);
  assert.equal(reserved, 0, `Invalid ICO reserved=${reserved}`);
  assert.equal(type, 1, `Invalid ICO type=${type} (expected 1)`);
  assert.ok(count >= 1, `ICO must contain >= 1 image entry (got ${count})`);

  const dirEnd = 6 + count * 16;
  assert.ok(dirEnd <= buf.length, `ICO directory truncated (${dirEnd} > ${buf.length})`);

  const entries = [];
  const intervals = [];

  for (let i = 0; i < count; i += 1) {
    const base = 6 + i * 16;
    const rawW = buf.readUInt8(base);
    const rawH = buf.readUInt8(base + 1);
    const width = rawW === 0 ? 256 : rawW;
    const height = rawH === 0 ? 256 : rawH;
    const colorCount = buf.readUInt8(base + 2);
    const entryReserved = buf.readUInt8(base + 3);
    const planes = buf.readUInt16LE(base + 4);
    const bpp = buf.readUInt16LE(base + 6);
    const bytesInRes = buf.readUInt32LE(base + 8);
    const imageOffset = buf.readUInt32LE(base + 12);

    assert.ok(bytesInRes > 0, `ICO entry ${i} (${width}x${height}) has bytesInRes=0`);
    assert.ok(imageOffset >= dirEnd, `ICO entry ${i} offset ${imageOffset} overlaps directory (< ${dirEnd})`);
    assert.ok(imageOffset + bytesInRes <= buf.length, `ICO entry ${i} range [${imageOffset}, ${imageOffset + bytesInRes}) exceeds EOF (${buf.length})`);

    for (const prev of intervals) {
      const overlaps = imageOffset < prev.end && (imageOffset + bytesInRes) > prev.start;
      assert.equal(overlaps, false, `ICO entry ${i} overlaps entry ${prev.index}`);
    }
    intervals.push({ index: i, start: imageOffset, end: imageOffset + bytesInRes });

    const slice = buf.subarray(imageOffset, imageOffset + bytesInRes);
    const isPng = slice.length >= 8 && slice.subarray(0, 8).equals(PNG_SIG);
    let payloadMeta = null;
    if (isPng) {
      const parsed = parsePng(slice);
      assert.equal(parsed.width, width, `ICO entry ${i} width ${width} != embedded PNG width ${parsed.width}`);
      assert.equal(parsed.height, height, `ICO entry ${i} height ${height} != embedded PNG height ${parsed.height}`);
      payloadMeta = { format: 'png', ...parsed };
    } else {
      assert.ok(slice.length >= 40, `ICO entry ${i} non-PNG DIB header truncated (${slice.length} < 40)`);
      const biSize = slice.readUInt32LE(0);
      assert.ok(biSize >= 40, `ICO entry ${i} invalid DIB biSize=${biSize}`);
      const dibW = slice.readInt32LE(4);
      const dibH = Math.floor(slice.readInt32LE(8) / 2);
      assert.equal(dibW, width, `ICO entry ${i} width ${width} != DIB width ${dibW}`);
      assert.equal(dibH, height, `ICO entry ${i} height ${height} != DIB height ${dibH}`);
      payloadMeta = { format: 'dib', width: dibW, height: dibH, bitDepth: slice.readUInt16LE(14) };
    }

    entries.push({
      index: i,
      width,
      height,
      colorCount,
      entryReserved,
      planes,
      bpp,
      bytesInRes,
      imageOffset,
      payload: payloadMeta,
    });
  }

  return { reserved, type, count, entries };
}

export function validateIcoCompleteness(parsedIco, requiredSizes = [16, 24, 32, 48, 64, 128, 256]) {
  assert.ok(parsedIco && Array.isArray(parsedIco.entries), 'Invalid parsedIco');
  const seen = new Set();
  for (const e of parsedIco.entries) {
    assert.equal(e.width, e.height, `Non-square ICO entry: ${e.width}x${e.height}`);
    const key = `${e.width}x${e.height}`;
    assert.equal(seen.has(key), false, `Duplicate ICO size entry: ${key}`);
    seen.add(key);
    assert.ok(e.bpp === 32 || e.bpp === 0, `Unexpected ICO bpp ${e.bpp} for ${key}`);
  }
  for (const sz of requiredSizes) {
    assert.equal(seen.has(`${sz}x${sz}`), true, `Missing required ICO slot: ${sz}x${sz}`);
  }
  return Array.from(seen);
}

export function resolveMacosBundleIconStrategy({
  hasActool = false,
  hasLight1024 = true,
  hasDark1024 = true,
  hasDarkIcns = true,
  staticIconEnv = 'auto',
  appleInterfaceStyle = null,
} = {}) {
  if (hasActool && hasLight1024 && hasDark1024) {
    return {
      mode: 'actool-car',
      assetsCarCompiled: true,
      injectCFBundleIconName: true,
      cfBundleIconName: 'AppIcon',
      cfBundleIconFile: 'AppIcon',
      selectedIcns: 'AppIcon.icns',
      xcassetsContentsJson: {
        images: [
          { filename: 'icon_light_1024.png', idiom: 'mac', scale: '2x', size: '512x512' },
          {
            appearances: [{ appearance: 'luminosity', value: 'dark' }],
            filename: 'icon_dark_1024.png',
            idiom: 'mac',
            scale: '2x',
            size: '512x512',
          },
        ],
        info: { author: 'xcode', version: 1 },
      },
      warning: null,
    };
  }

  let resolved = String(staticIconEnv || 'auto').trim().toLowerCase();
  let warning = null;
  if (resolved !== 'light' && resolved !== 'dark' && resolved !== 'auto') {
    warning = `Unknown INCHWISE_STATIC_ICON=${staticIconEnv}, falling back to auto`;
    resolved = 'auto';
  }
  if (resolved === 'auto') {
    resolved = appleInterfaceStyle === 'Dark' ? 'dark' : 'light';
  }
  let selectedIcns = 'AppIcon.icns';
  if (resolved === 'dark') {
    if (hasDarkIcns) {
      selectedIcns = 'AppIcon-Dark.icns';
    } else {
      warning = 'AppIcon-Dark.icns missing, retaining Light AppIcon.icns';
      resolved = 'light';
    }
  }

  return {
    mode: 'static-fallback',
    assetsCarCompiled: false,
    injectCFBundleIconName: false,
    cfBundleIconName: null,
    cfBundleIconFile: 'AppIcon',
    resolvedTheme: resolved,
    selectedIcns,
    warning,
  };
}

export function resolveWindowsAppsUseLightTheme(rawValue) {
  if (rawValue === null || rawValue === undefined || rawValue === '') {
    return { lightTheme: true, trayVariant: 'light', registryValue: 1, defaulted: true, reason: 'missing' };
  }
  let parsed = null;
  if (typeof rawValue === 'number') {
    if (Number.isInteger(rawValue)) parsed = rawValue;
  } else if (typeof rawValue === 'string') {
    const trimmed = rawValue.trim();
    if (/^0x[0-9a-f]+$/i.test(trimmed)) {
      parsed = parseInt(trimmed, 16);
    } else if (/^\d+$/.test(trimmed)) {
      parsed = Number(trimmed);
    }
  }
  if (parsed === 0) {
    return { lightTheme: false, trayVariant: 'dark', registryValue: 0, defaulted: false, reason: 'explicit-dark' };
  }
  if (parsed === 1) {
    return { lightTheme: true, trayVariant: 'light', registryValue: 1, defaulted: false, reason: 'explicit-light' };
  }
  return { lightTheme: true, trayVariant: 'light', registryValue: 1, defaulted: true, reason: 'invalid-or-out-of-range' };
}

export function createThemeSwitchDebouncer({ debounceMs = 150, onApply } = {}) {
  let timer = null;
  let pendingTheme = null;
  let pendingFlag = false;
  let applyCount = 0;
  const appliedHistory = [];

  const applyNow = (theme) => {
    applyCount += 1;
    appliedHistory.push(theme);
    if (typeof onApply === 'function') {
      onApply(theme, applyCount);
    }
  };

  return {
    notify(theme) {
      pendingTheme = theme;
      pendingFlag = true;
      if (timer) clearTimeout(timer);
      timer = setTimeout(() => {
        const finalTheme = pendingTheme;
        timer = null;
        pendingTheme = null;
        pendingFlag = false;
        applyNow(finalTheme);
      }, debounceMs);
    },
    flush() {
      if (timer) {
        clearTimeout(timer);
        timer = null;
      }
      if (pendingFlag) {
        const finalTheme = pendingTheme;
        pendingTheme = null;
        pendingFlag = false;
        applyNow(finalTheme);
      }
    },
    cancel() {
      if (timer) {
        clearTimeout(timer);
        timer = null;
      }
      pendingTheme = null;
      pendingFlag = false;
    },
    getApplyCount: () => applyCount,
    getAppliedHistory: () => [...appliedHistory],
    hasPending: () => pendingFlag,
  };
}

export function analyzeTray18x18Pixels(rgba, width = 18, height = 18) {
  const total = width * height;
  assert.equal(rgba.length, total * 4, `Expected ${total * 4} RGBA bytes, got ${rgba.length}`);

  let opaqueCount = 0;
  let borderOpaqueCount = 0;
  let borderTotal = 0;
  let edgeTransitions = 0;

  const isActive = (x, y) => rgba[(y * width + x) * 4 + 3] >= 64;

  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const active = isActive(x, y);
      if (active) opaqueCount += 1;
      const onBorder = x === 0 || y === 0 || x === width - 1 || y === height - 1;
      if (onBorder) {
        borderTotal += 1;
        if (active) borderOpaqueCount += 1;
      }
      if (x + 1 < width && active !== isActive(x + 1, y)) edgeTransitions += 1;
      if (y + 1 < height && active !== isActive(x, y + 1)) edgeTransitions += 1;
    }
  }

  const opaqueFraction = opaqueCount / total;
  const borderClearFraction = 1 - borderOpaqueCount / borderTotal;
  const isBlank = opaqueFraction < 0.05;
  const isSolidBlob = opaqueFraction > 0.85;
  const isCrispGlyph = opaqueFraction >= 0.08 && opaqueFraction <= 0.55 && edgeTransitions >= 24;

  return {
    width,
    height,
    opaqueCount,
    opaqueFraction,
    borderClearFraction,
    edgeTransitions,
    isBlank,
    isSolidBlob,
    isCrispGlyph,
  };
}

export function buildMenuBarTray18Svg(strokeColor = '#1A1A1D') {
  const goldenAngle = 2.399963229728653;
  const circles = [];
  for (let i = 1; i <= 8; i += 1) {
    const r = 6.1 * Math.sqrt(i / 8);
    const theta = i * goldenAngle;
    const cx = (9 + r * Math.cos(theta)).toFixed(2);
    const cy = (9 + r * Math.sin(theta)).toFixed(2);
    const cr = i <= 3 ? 1.15 : 1.05;
    circles.push(`<circle cx="${cx}" cy="${cy}" r="${cr}" fill="none" stroke="${strokeColor}" stroke-width="1.05"/>`);
  }
  return `<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 18 18"><circle cx="9" cy="9" r="1.45" fill="${strokeColor}"/>${circles.join('')}</svg>`;
}

export async function renderPngInPlaywrightCanvas(page, pngBuf, width, height) {
  const b64 = pngBuf.toString('base64');
  return page.evaluate(async ({ dataUrl, w, h }) => {
    const img = new Image();
    await new Promise((resolve, reject) => {
      img.onload = resolve;
      img.onerror = () => reject(new Error('Failed to decode PNG in Playwright Image'));
      img.src = dataUrl;
    });
    const canvas = document.createElement('canvas');
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext('2d');
    ctx.clearRect(0, 0, w, h);
    ctx.drawImage(img, 0, 0, w, h);
    const data = ctx.getImageData(0, 0, w, h).data;
    return {
      naturalWidth: img.naturalWidth,
      naturalHeight: img.naturalHeight,
      rgba: Array.from(data),
    };
  }, { dataUrl: `data:image/png;base64,${b64}`, w: width, h: height });
}

export async function renderSvgInPlaywrightCanvas(page, svgMarkup, width = 18, height = 18) {
  const b64 = Buffer.from(svgMarkup, 'utf8').toString('base64');
  return page.evaluate(async ({ dataUrl, w, h }) => {
    const img = new Image();
    await new Promise((resolve, reject) => {
      img.onload = resolve;
      img.onerror = () => reject(new Error('Failed to decode SVG in Playwright Image'));
      img.src = dataUrl;
    });
    const canvas = document.createElement('canvas');
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext('2d');
    ctx.clearRect(0, 0, w, h);
    ctx.drawImage(img, 0, 0, w, h);
    return Array.from(ctx.getImageData(0, 0, w, h).data);
  }, { dataUrl: `data:image/svg+xml;base64,${b64}`, w: width, h: height });
}
