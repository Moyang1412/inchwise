import assert from 'node:assert/strict';

export const SKETCHBOOK_TOKENS = {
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
  },
  dark: {
    paper: '#151518',
    sidebarPaper: '#19191D',
    cardPaper: '#1D1D21',
    subtlePaper: '#232328',
    ink: '#F1F0EB',
    inkMuted: '#A3A3AB',
    brandBlue: '#4DB8FF',
    brandCoral: '#FF7399',
  },
};

export function parseCssColor(colorStr) {
  if (!colorStr || typeof colorStr !== 'string') return null;
  const s = colorStr.trim();
  if (s.toLowerCase() === 'transparent') {
    return { r: 0, g: 0, b: 0, a: 0 };
  }
  const hexMatch = s.match(/^#([0-9a-f]{3}|[0-9a-f]{6})$/i);
  if (hexMatch) {
    let hex = hexMatch[1];
    if (hex.length === 3) {
      hex = hex.split('').map((c) => c + c).join('');
    }
    return {
      r: parseInt(hex.slice(0, 2), 16),
      g: parseInt(hex.slice(2, 4), 16),
      b: parseInt(hex.slice(4, 6), 16),
      a: 1,
    };
  }
  const rgbMatch = s.match(/^rgba?\(\s*([\d.]+)\s*[,\s]\s*([\d.]+)\s*[,\s]\s*([\d.]+)(?:\s*[,/]\s*([\d.]+%?))?\s*\)$/i);
  if (rgbMatch) {
    let alpha = 1;
    if (rgbMatch[4] !== undefined) {
      alpha = rgbMatch[4].endsWith('%') ? Number(rgbMatch[4].slice(0, -1)) / 100 : Number(rgbMatch[4]);
    }
    return {
      r: Number(rgbMatch[1]),
      g: Number(rgbMatch[2]),
      b: Number(rgbMatch[3]),
      a: Math.max(0, Math.min(1, alpha)),
    };
  }
  return null;
}

export function alphaComposite(fg, bg) {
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
}

export function computeRelativeLuminance({ r, g, b }) {
  const channel = (v) => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
}

export function computeContrastRatio(fgInput, bgInput) {
  const rawFg = typeof fgInput === 'string' ? parseCssColor(fgInput) : fgInput;
  const rawBg = typeof bgInput === 'string' ? parseCssColor(bgInput) : bgInput;
  assert.ok(rawFg && rawBg, `Invalid colors for contrast check: ${String(fgInput)} vs ${String(bgInput)}`);
  const bg = (rawBg.a ?? 1) < 1
    ? alphaComposite(rawBg, { r: 255, g: 255, b: 255, a: 1 })
    : rawBg;
  const fg = (rawFg.a ?? 1) < 1 ? alphaComposite(rawFg, bg) : rawFg;
  const l1 = computeRelativeLuminance(fg);
  const l2 = computeRelativeLuminance(bg);
  const lighter = Math.max(l1, l2);
  const darker = Math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

export function verifyThemeTokens(tokens, theme = 'light') {
  const paper = parseCssColor(tokens.paper);
  const ink = parseCssColor(tokens.ink);
  const inkMuted = parseCssColor(tokens.inkMuted);
  assert.ok(paper && ink && inkMuted, `${theme}: missing paper/ink/inkMuted color tokens`);

  const paperLum = computeRelativeLuminance(paper);
  if (theme === 'light') {
    assert.ok(paperLum >= 0.85, `Light paper luminance ${paperLum.toFixed(3)} must be >= 0.85`);
  } else {
    assert.ok(paperLum <= 0.12, `Dark paper luminance ${paperLum.toFixed(3)} must be <= 0.12`);
  }

  const inkContrast = computeContrastRatio(ink, paper);
  const mutedContrast = computeContrastRatio(inkMuted, paper);
  assert.ok(inkContrast >= 4.5, `${theme} ink contrast ${inkContrast.toFixed(2)} must be >= 4.5:1`);
  assert.ok(mutedContrast >= 4.5, `${theme} inkMuted contrast ${mutedContrast.toFixed(2)} must be >= 4.5:1`);

  return { theme, paperLum, inkContrast, mutedContrast };
}

export async function checkLayoutGeometry(page, { theme = 'light' } = {}) {
  const metrics = await page.evaluate(() => {
    const CANVAS_WHITE = { r: 255, g: 255, b: 255, a: 1 };

    const parseRgba = (colorStr) => {
      if (!colorStr || typeof colorStr !== 'string') return null;
      const s = colorStr.trim();
      if (s.toLowerCase() === 'transparent') return { r: 0, g: 0, b: 0, a: 0 };
      const hexMatch = s.match(/^#([0-9a-f]{3}|[0-9a-f]{6})$/i);
      if (hexMatch) {
        let hex = hexMatch[1];
        if (hex.length === 3) hex = hex.split('').map((c) => c + c).join('');
        return {
          r: parseInt(hex.slice(0, 2), 16),
          g: parseInt(hex.slice(2, 4), 16),
          b: parseInt(hex.slice(4, 6), 16),
          a: 1,
        };
      }
      const m = s.match(/^rgba?\(\s*([\d.]+)\s*[,\s]\s*([\d.]+)\s*[,\s]\s*([\d.]+)(?:\s*[,/]\s*([\d.]+%?))?\s*\)$/i);
      if (!m) return null;
      let a = 1;
      if (m[4] !== undefined) {
        a = m[4].endsWith('%') ? Number(m[4].slice(0, -1)) / 100 : Number(m[4]);
      }
      return {
        r: Number(m[1]),
        g: Number(m[2]),
        b: Number(m[3]),
        a: Math.max(0, Math.min(1, a)),
      };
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

    const resolveElementBackground = (el) => {
      const chain = [];
      let cur = el;
      while (cur) {
        chain.push(cur);
        cur = cur.parentElement;
      }
      let bg = CANVAS_WHITE;
      for (let i = chain.length - 1; i >= 0; i -= 1) {
        const c = parseRgba(getComputedStyle(chain[i]).backgroundColor);
        if (c && c.a > 0) {
          bg = compositeOver(c, bg);
        }
      }
      return bg;
    };

    const docEl = document.documentElement;
    const body = document.body;
    const rawHtmlBgColor = getComputedStyle(docEl).backgroundColor;
    const rawBodyBgColor = body ? getComputedStyle(body).backgroundColor : 'rgba(0, 0, 0, 0)';
    const htmlBg = parseRgba(rawHtmlBgColor) || { r: 0, g: 0, b: 0, a: 0 };
    const bodyBg = parseRgba(rawBodyBgColor) || { r: 0, g: 0, b: 0, a: 0 };

    let effectivePageBg = compositeOver(bodyBg, compositeOver(htmlBg, CANVAS_WHITE));
    if (htmlBg.a === 0 && bodyBg.a === 0) {
      const rootCandidates = [
        document.getElementById('root'),
        document.getElementById('app'),
        document.querySelector('main'),
      ].filter(Boolean);
      for (const container of rootCandidates) {
        const rect = container.getBoundingClientRect();
        const fillsViewport = rect.width >= window.innerWidth * 0.9 && rect.height >= window.innerHeight * 0.9;
        if (fillsViewport) {
          const c = parseRgba(getComputedStyle(container).backgroundColor);
          if (c && c.a > 0) {
            effectivePageBg = compositeOver(c, effectivePageBg);
            break;
          }
        }
      }
    }

    const rawFg = parseRgba((body && getComputedStyle(body).color) || getComputedStyle(docEl).color) || { r: 0, g: 0, b: 0, a: 1 };
    const effectiveFg = compositeOver(rawFg, effectivePageBg);

    const bgColor = toCssRgb(effectivePageBg);
    const fgColor = toCssRgb(effectiveFg);
    const horizontalOverflow = docEl.scrollWidth > docEl.clientWidth + 1;

    const lowContrastElements = [];
    const textEls = Array.from(document.querySelectorAll('h1, h2, h3, h4, p, span, a, button, label, li, td, th, [data-stat], .stat-value, .muted'));
    for (const el of textEls) {
      const hasDirectText = Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent.trim().length > 0);
      if (!hasDirectText) continue;
      if (el.closest('[aria-hidden="true"]') || el.hasAttribute('disabled')) continue;
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity) === 0) continue;
      const rect = el.getBoundingClientRect();
      if (rect.width === 0 || rect.height === 0) continue;

      const elBg = resolveElementBackground(el);
      const parsedFg = parseRgba(cs.color);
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

    const statEls = Array.from(document.querySelectorAll('[data-stat], .stat-value, .tabular-nums'));
    const badTabular = statEls
      .filter((el) => !getComputedStyle(el).fontVariantNumeric.includes('tabular-nums'))
      .map((el) => el.textContent?.trim() || el.tagName);

    const interactiveEls = Array.from(document.querySelectorAll('button, a, [role="button"], input, select'));
    const smallTargets = [];
    const clippedElements = [];
    for (const el of interactiveEls) {
      const rect = el.getBoundingClientRect();
      if (rect.width === 0 && rect.height === 0) continue;
      if (rect.height < 24 || rect.width < 24) {
        smallTargets.push({ tag: el.tagName, text: el.textContent?.trim(), w: rect.width, h: rect.height });
      }
      if (el.scrollWidth > el.clientWidth + 2) {
        clippedElements.push({ tag: el.tagName, text: el.textContent?.trim(), sw: el.scrollWidth, cw: el.clientWidth });
      }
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

    const primaryButtons = document.querySelectorAll('[data-primary="true"], .btn-primary').length;

    return {
      bgColor,
      fgColor,
      rawHtmlBgColor,
      rawBodyBgColor,
      lowContrastElements,
      horizontalOverflow,
      scrollWidth: docEl.scrollWidth,
      clientWidth: docEl.clientWidth,
      badTabular,
      smallTargets,
      clippedElements,
      borderedContainerNesting,
      primaryButtons,
    };
  });

  const bg = parseCssColor(metrics.bgColor);
  const fg = parseCssColor(metrics.fgColor);
  assert.ok(bg && fg, `Unable to parse computed body colors: bg=${metrics.bgColor}, fg=${metrics.fgColor}`);
  const bgLum = computeRelativeLuminance(bg);
  const contrast = computeContrastRatio(fg, bg);

  if (theme === 'light') {
    assert.ok(bgLum >= 0.85, `Light mode background luminance ${bgLum.toFixed(3)} < 0.85`);
  } else {
    assert.ok(bgLum <= 0.12, `Dark mode background luminance ${bgLum.toFixed(3)} > 0.12`);
  }
  assert.ok(contrast >= 4.5, `Body text contrast ${contrast.toFixed(2)} < 4.5:1`);
  assert.deepEqual(
    metrics.lowContrastElements,
    [],
    `Low-contrast text elements detected: ${JSON.stringify(metrics.lowContrastElements)}`,
  );
  assert.equal(metrics.horizontalOverflow, false, `Horizontal overflow detected: ${metrics.scrollWidth} > ${metrics.clientWidth}`);
  assert.deepEqual(metrics.badTabular, [], `Elements missing tabular-nums: ${metrics.badTabular.join(', ')}`);
  assert.deepEqual(metrics.smallTargets, [], `Hit targets < 24px: ${JSON.stringify(metrics.smallTargets)}`);
  assert.deepEqual(metrics.clippedElements, [], `Clipped controls: ${JSON.stringify(metrics.clippedElements)}`);
  assert.equal(metrics.borderedContainerNesting, 0, 'Nested bordered containers detected');
  assert.ok(metrics.primaryButtons <= 1, `Too many primary buttons on screen: ${metrics.primaryButtons}`);

  return { ...metrics, bgLum, contrast };
}
