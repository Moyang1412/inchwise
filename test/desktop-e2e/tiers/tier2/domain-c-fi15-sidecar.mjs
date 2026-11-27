import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import zlib from 'node:zlib';
import { stripJsComments } from '../tier1/domain-c-fi15-sidecar.mjs';

const REPO_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..', '..', '..');
const SIDECAR_SRC = path.join(REPO_ROOT, 'sidecar', 'src');

async function importSidecar(rel) {
  return import(pathToFileURL(path.join(SIDECAR_SRC, rel)).href);
}

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n += 1) {
    let c = n;
    for (let k = 0; k < 8; k += 1) {
      c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const typeBuf = Buffer.from(type, 'ascii');
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([len, typeBuf, data, crcBuf]);
}

function buildValid8x8Png() {
  const sig = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(8, 0);
  ihdr.writeUInt32BE(8, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  const rowLen = 1 + 8 * 4;
  const raw = Buffer.alloc(rowLen * 8);
  for (let y = 0; y < 8; y += 1) {
    raw[y * rowLen] = 0;
    for (let x = 0; x < 8; x += 1) {
      const idx = y * rowLen + 1 + x * 4;
      raw[idx] = 41;
      raw[idx + 1] = 143;
      raw[idx + 2] = 250;
      raw[idx + 3] = 255;
    }
  }
  const idat = zlib.deflateSync(raw);
  return Buffer.concat([sig, pngChunk('IHDR', ihdr), pngChunk('IDAT', idat), pngChunk('IEND', Buffer.alloc(0))]);
}

const REGEX_PREV_KEYWORDS = new Set([
  'return', 'throw', 'case', 'default', 'typeof', 'void', 'delete',
  'in', 'instanceof', 'new', 'yield', 'await', 'else', 'do', 'of',
]);
const REGEX_PREV_PUNCT = new Set(['(', '[', '{', ',', ';', ':', '?', '=', '!', '&', '|', '^', '~', '+', '-', '*', '/', '%', '<', '>']);

function stripJsStringsAndComments(source) {
  let out = '';
  let i = 0;
  let state = 'code'; // code | single | double | template | lineComment | blockComment | regex
  const stack = [];
  let exprStart = true;
  let regexInClass = false;

  while (i < source.length) {
    const ch = source[i];
    const next = source[i + 1];
    if (state === 'code') {
      if (ch === '/' && next === '/') {
        state = 'lineComment';
        i += 2;
        continue;
      }
      if (ch === '/' && next === '*') {
        state = 'blockComment';
        i += 2;
        continue;
      }
      if (ch === '/' && exprStart) {
        state = 'regex';
        regexInClass = false;
        out += ch;
        i += 1;
        continue;
      }
      if (ch === "'") {
        state = 'single';
        exprStart = false;
        out += ch;
        i += 1;
        continue;
      }
      if (ch === '"') {
        state = 'double';
        exprStart = false;
        out += ch;
        i += 1;
        continue;
      }
      if (ch === '`') {
        state = 'template';
        exprStart = false;
        out += ch;
        i += 1;
        continue;
      }
      if (ch === '{') {
        stack.push('code');
        exprStart = true;
        out += ch;
        i += 1;
        continue;
      }
      if (ch === '}') {
        const parent = stack.pop();
        if (parent === 'template') {
          state = 'template';
          exprStart = false;
        } else {
          exprStart = true;
        }
        out += ch;
        i += 1;
        continue;
      }
      if (/[A-Za-z_$]/.test(ch)) {
        let j = i + 1;
        while (j < source.length && /[A-Za-z0-9_$]/.test(source[j])) j += 1;
        const word = source.slice(i, j);
        out += word;
        exprStart = REGEX_PREV_KEYWORDS.has(word);
        i = j;
        continue;
      }
      if (/[0-9]/.test(ch)) {
        let j = i + 1;
        while (j < source.length && /[0-9A-Za-z_.]/.test(source[j])) j += 1;
        out += source.slice(i, j);
        exprStart = false;
        i = j;
        continue;
      }
      if (!/\s/.test(ch)) {
        if ((ch === '+' && next === '+') || (ch === '-' && next === '-')) {
          out += ch + next;
          exprStart = false;
          i += 2;
          continue;
        }
        exprStart = REGEX_PREV_PUNCT.has(ch);
      }
      out += ch;
      i += 1;
    } else if (state === 'lineComment') {
      if (ch === '\n' || ch === '\r') {
        state = 'code';
        out += ch;
      }
      i += 1;
    } else if (state === 'blockComment') {
      if (ch === '*' && next === '/') {
        state = 'code';
        i += 2;
      } else {
        if (ch === '\n') out += '\n';
        i += 1;
      }
    } else if (state === 'regex') {
      out += ch;
      if (ch === '\\' && i + 1 < source.length) {
        out += source[i + 1];
        i += 2;
        continue;
      }
      if (ch === '[') regexInClass = true;
      else if (ch === ']' && regexInClass) regexInClass = false;
      else if (ch === '/' && !regexInClass) {
        state = 'code';
        exprStart = false;
      } else if (ch === '\n' || ch === '\r') {
        state = 'code';
        exprStart = true;
      }
      i += 1;
    } else if (state === 'single' || state === 'double') {
      const quote = state === 'single' ? "'" : '"';
      if (ch === '\\' && i + 1 < source.length) {
        i += 2;
        continue;
      }
      if (ch === quote) {
        out += quote;
        state = 'code';
        exprStart = false;
      }
      i += 1;
    } else if (state === 'template') {
      if (ch === '\\' && i + 1 < source.length) {
        i += 2;
        continue;
      }
      if (ch === '$' && next === '{') {
        out += '${';
        stack.push('template');
        state = 'code';
        exprStart = true;
        i += 2;
        continue;
      }
      if (ch === '`') {
        out += '`';
        state = 'code';
        exprStart = false;
      } else if (ch === '\n') {
        out += '\n';
      }
      i += 1;
    }
  }
  return out;
}

function skipQuoted(source, idx) {
  const quote = source[idx];
  for (let i = idx + 1; i < source.length; i += 1) {
    if (source[i] === '\\') {
      i += 1;
      continue;
    }
    if (quote === '`' && source[i] === '$' && source[i + 1] === '{') {
      let depth = 1;
      i += 2;
      while (i < source.length && depth > 0) {
        const c = source[i];
        if (c === '\'' || c === '"' || c === '`') {
          i = skipQuoted(source, i);
        } else if (c === '{') {
          depth += 1;
        } else if (c === '}') {
          depth -= 1;
          if (depth === 0) break;
        }
        i += 1;
      }
      continue;
    }
    if (source[i] === quote) return i;
  }
  return source.length - 1;
}

function skipRegexLiteral(source, idx) {
  let inClass = false;
  for (let i = idx + 1; i < source.length; i += 1) {
    const ch = source[i];
    if (ch === '\\') {
      i += 1;
      continue;
    }
    if (ch === '[') {
      inClass = true;
    } else if (ch === ']' && inClass) {
      inClass = false;
    } else if (ch === '/' && !inClass) {
      let end = i;
      while (end + 1 < source.length && /[a-z]/i.test(source[end + 1])) {
        end += 1;
      }
      return end;
    } else if (ch === '\n' || ch === '\r') {
      return i - 1;
    }
  }
  return source.length - 1;
}

function isRegexStartAt(source, slashIdx) {
  const next = source[slashIdx + 1];
  if (next === '/' || next === '*') return false;
  let j = slashIdx - 1;
  while (j >= 0 && /\s/.test(source[j])) j -= 1;
  if (j < 0) return true;
  const prev = source[j];
  if ((prev === '+' && source[j - 1] === '+') || (prev === '-' && source[j - 1] === '-')) {
    return false;
  }
  if (REGEX_PREV_PUNCT.has(prev)) return true;
  if (prev === '.') return false;
  if (/[A-Za-z0-9_$]/.test(prev)) {
    let k = j - 1;
    while (k >= 0 && /[A-Za-z0-9_$]/.test(source[k])) k -= 1;
    const word = source.slice(k + 1, j + 1);
    return REGEX_PREV_KEYWORDS.has(word);
  }
  return false;
}

function skipNonCodeToken(source, idx) {
  const ch = source[idx];
  if (ch === '\'' || ch === '"' || ch === '`') {
    return skipQuoted(source, idx);
  }
  if (ch === '/' && source[idx + 1] === '/') {
    const nl = source.indexOf('\n', idx + 2);
    return nl === -1 ? source.length - 1 : nl - 1;
  }
  if (ch === '/' && source[idx + 1] === '*') {
    const end = source.indexOf('*/', idx + 2);
    return end === -1 ? source.length - 1 : end + 1;
  }
  if (ch === '/' && isRegexStartAt(source, idx)) {
    return skipRegexLiteral(source, idx);
  }
  return -1;
}

export function findMatchingCloseParen(source, openIdx) {
  if (openIdx < 0 || source[openIdx] !== '(') return -1;
  let depth = 0;
  for (let i = openIdx; i < source.length; i += 1) {
    const skipped = skipNonCodeToken(source, i);
    if (skipped >= 0) {
      i = skipped;
      continue;
    }
    const ch = source[i];
    if (ch === '(') depth += 1;
    else if (ch === ')') {
      depth -= 1;
      if (depth === 0) return i;
    }
  }
  return -1;
}

export function findTopLevelSemicolon(source, startIdx) {
  let parenDepth = 0;
  let bracketDepth = 0;
  let braceDepth = 0;
  for (let i = startIdx; i < source.length; i += 1) {
    const skipped = skipNonCodeToken(source, i);
    if (skipped >= 0) {
      i = skipped;
      continue;
    }
    const ch = source[i];
    if (ch === '(') parenDepth += 1;
    else if (ch === ')') {
      if (parenDepth > 0) parenDepth -= 1;
    } else if (ch === '[') bracketDepth += 1;
    else if (ch === ']') {
      if (bracketDepth > 0) bracketDepth -= 1;
    } else if (ch === '{') braceDepth += 1;
    else if (ch === '}') {
      if (braceDepth > 0) braceDepth -= 1;
    } else if (ch === ';' && parenDepth === 0 && bracketDepth === 0 && braceDepth === 0) {
      return i;
    }
  }
  return -1;
}

export function findFunctionBodyOpenBrace(cleanedSource, startIdx) {
  if (startIdx < 0) return -1;
  let parenDepth = 0;
  let sawParen = false;
  let sawArrow = false;
  for (let i = startIdx; i < cleanedSource.length; i += 1) {
    const skipped = skipNonCodeToken(cleanedSource, i);
    if (skipped >= 0) {
      i = skipped;
      continue;
    }
    const ch = cleanedSource[i];
    if (ch === '(') {
      parenDepth += 1;
      sawParen = true;
    } else if (ch === ')') {
      if (parenDepth > 0) parenDepth -= 1;
    } else if (parenDepth === 0) {
      if (ch === '=' && cleanedSource[i + 1] === '>') {
        sawArrow = true;
        i += 1;
      } else if (ch === '{') {
        if (sawParen || sawArrow) return i;
        return i;
      } else if (ch === ';') {
        return -1;
      }
    }
  }
  return -1;
}

export function extractFunctionBodyFrom(cleanedSource, startIdx) {
  if (startIdx < 0) return '';
  const openBrace = findFunctionBodyOpenBrace(cleanedSource, startIdx);
  if (openBrace < 0) return '';
  let depth = 0;
  for (let i = openBrace; i < cleanedSource.length; i += 1) {
    const skipped = skipNonCodeToken(cleanedSource, i);
    if (skipped >= 0) {
      i = skipped;
      continue;
    }
    const ch = cleanedSource[i];
    if (ch === '{') depth += 1;
    else if (ch === '}') {
      depth -= 1;
      if (depth === 0) return cleanedSource.slice(startIdx, i + 1);
    }
  }
  return cleanedSource.slice(startIdx);
}

export function extractFunctionBody(cleanedSource, signaturePrefix) {
  return extractFunctionBodyFrom(cleanedSource, cleanedSource.indexOf(signaturePrefix));
}

function findLocalHelperStart(cleanedSource, fnName) {
  const escaped = fnName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const declRe = new RegExp(
    `(?:^|\\n)\\s*(?:export\\s+)?(?:async\\s+)?function\\s+${escaped}\\s*\\(`
    + `|(?:^|\\n)\\s*(?:export\\s+)?(?:const|let|var)\\s+${escaped}\\s*=\\s*(?:async\\s*)?`,
    'g',
  );
  let m;
  while ((m = declRe.exec(cleanedSource)) !== null) {
    const start = m.index + (m[0].startsWith('\n') ? 1 : 0);
    if (/^(?:export\s+)?(?:async\s+)?function\b/.test(cleanedSource.slice(start))) {
      return start;
    }
    const rhsIdx = m.index + m[0].length;
    const rhsTail = cleanedSource.slice(rhsIdx);
    if (/^(?:function\b|[A-Za-z_$][A-Za-z0-9_$]*\s*=>)/.test(rhsTail)) {
      return start;
    }
    if (cleanedSource[rhsIdx] === '(') {
      const closeIdx = findMatchingCloseParen(cleanedSource, rhsIdx);
      if (closeIdx >= 0) {
        let after = closeIdx + 1;
        while (after < cleanedSource.length && /\s/.test(cleanedSource[after])) after += 1;
        if (cleanedSource.slice(after, after + 2) === '=>') {
          return start;
        }
      }
    }
  }
  return -1;
}

function extractFunctionAndLocalHelpers(cleanedSource, signaturePrefixes) {
  let rootBody = '';
  for (const prefix of signaturePrefixes) {
    rootBody = extractFunctionBody(cleanedSource, prefix);
    if (rootBody) break;
  }
  if (!rootBody) return '';

  const chunks = [rootBody];
  const queue = [rootBody];
  const visited = new Set(['makeThumbnailJPEG']);

  while (queue.length > 0) {
    const body = queue.shift();
    for (const m of body.matchAll(/\b([A-Za-z_$][A-Za-z0-9_$]*)\s*\(/g)) {
      const fnName = m[1];
      if (visited.has(fnName)) continue;
      visited.add(fnName);

      const start = findLocalHelperStart(cleanedSource, fnName);
      if (start < 0) continue;
      const braceIdx = findFunctionBodyOpenBrace(cleanedSource, start);
      const semiIdx = findTopLevelSemicolon(cleanedSource, start);
      let helperBody = '';
      if (braceIdx >= 0 && (semiIdx < 0 || braceIdx < semiIdx)) {
        helperBody = extractFunctionBodyFrom(cleanedSource, start);
      } else if (semiIdx >= 0) {
        helperBody = cleanedSource.slice(start, semiIdx + 1);
      }
      if (helperBody) {
        chunks.push(helperBody);
        queue.push(helperBody);
      }
    }
  }

  return chunks.join('\n');
}

function makeSidecarSandbox(ctx, label = 'fi15-t2') {
  const base = ctx.sandbox.makeTempDir(label);
  const home = path.join(base, 'home');
  const support = path.join(base, 'support');
  const appdata = path.join(base, 'appdata');
  const localAppData = path.join(base, 'localappdata');
  const tmp = path.join(base, 'tmp');
  const workspace = path.join(base, 'workspace');
  const thumbs = path.join(base, 'thumbs');
  for (const d of [home, support, appdata, localAppData, tmp, workspace, thumbs]) {
    fs.mkdirSync(d, { recursive: true, mode: 0o700 });
  }
  const configPath = path.join(base, 'sidecar-config.json');
  const dbPath = path.join(base, 'hub.db');
  const env = ctx.sandbox.sanitizedChildEnv({
    HOME: home,
    USERPROFILE: home,
    APPDATA: appdata,
    LOCALAPPDATA: localAppData,
    TMPDIR: tmp,
    TEMP: tmp,
    TMP: tmp,
    INCHWISE_SUPPORT: support,
    INCHWISE_ROOT: workspace,
    INCHWISE_BIN: path.join(base, 'nonexistent-bin'),
    SIDECAR_CONFIG: configPath,
    SIDECAR_DB: dbPath,
    SIDECAR_DATA_DIR: base,
  });
  return { base, home, support, appdata, localAppData, tmp, workspace, thumbs, configPath, dbPath, env };
}

export const cases = [
  {
    id: 'FI-15-T2-01',
    feature: 'FI-15',
    tier: 2,
    title: 'Widget HTTP auth/method boundaries (401, 405, 410, 404 spoofed PNG), weak/placeholder token & EADDRINUSE',
    tags: ['fi-15', 'sidecar', 'widget', 'security', 'boundary'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-widget-t2');
      const { startWidgetServer, isWeakWidgetToken } = await importSidecar('widget-server.mjs');
      const hubPath = path.join(SIDECAR_SRC, 'hub.mjs');

      // Weak / placeholder token rejections
      for (const bad of ['', 'short', '12345678901234567890123', 'REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN']) {
        assert.equal(isWeakWidgetToken(bad), true);
        await ctx.assert.throwsAsync(
          () => startWidgetServer({ config: { web: { host: '127.0.0.1', port: 0, widgetToken: bad } }, thumbCacheDir: sb.thumbs }),
          /24 位的随机口令/,
        );
      }

      // hub.mjs web exits 1 with placeholder token
      fs.writeFileSync(
        sb.configPath,
        JSON.stringify({ web: { host: '127.0.0.1', port: 0, widgetToken: 'REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN' } }),
        { encoding: 'utf8', mode: 0o600 },
      );
      const webWeakRes = await ctx.sandbox.runCmd(process.execPath, [hubPath, 'web'], {
        cwd: sb.workspace,
        env: sb.env,
        timeoutMs: 10000,
      });
      assert.equal(webWeakRes.status, 1);

      // Spoofed .png (text bytes, not real PNG) -> /api/widget/img must reject with 404
      const fakePng = path.join(sb.workspace, 'spoof.png');
      fs.writeFileSync(fakePng, '<html>not a png</html>', 'utf8');
      const validToken = 'valid-readonly-token-24plus-chars-xyz';
      const srv = await startWidgetServer({
        config: { web: { host: '127.0.0.1', port: 0, widgetToken: validToken } },
        host: '127.0.0.1',
        port: 0,
        thumbCacheDir: sb.thumbs,
        getSummary: () => ({
          totalFollowers: 100,
          brands: [],
          latestEpisode: { title: 'x', coverPath: fakePng },
        }),
      });

      try {
        const port = srv.server.address().port;
        const base = `http://127.0.0.1:${port}`;

        // 405 on mutating methods
        for (const method of ['POST', 'PUT', 'DELETE', 'PATCH']) {
          const res = await fetch(`${base}/api/widget?t=${validToken}`, { method });
          ctx.assert.httpStatus(res, 405, `${method} /api/widget`);
        }

        // 401 on missing / wrong / short / placeholder tokens
        for (const t of ['', 'wrong-token-00000000000000', 'short', 'REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN']) {
          const res = await fetch(`${base}/api/widget${t ? `?t=${encodeURIComponent(t)}` : ''}`);
          ctx.assert.httpStatus(res, 401, `401 for token=${t}`);
        }

        // 410 on legacy /api/widget/code
        const goneRes = await fetch(`${base}/api/widget/code?t=${validToken}`);
        ctx.assert.httpStatus(goneRes, 410, '/api/widget/code');

        // 404 on unknown route and spoofed .png
        ctx.assert.httpStatus(await fetch(`${base}/api/unknown?t=${validToken}`), 404, 'unknown path');
        ctx.assert.httpStatus(await fetch(`${base}/api/widget/img?t=${validToken}`), 404, 'spoofed png');

        // EADDRINUSE on same occupied port
        await ctx.assert.throwsAsync(
          () => startWidgetServer({
            config: { web: { host: '127.0.0.1', port, widgetToken: validToken } },
            host: '127.0.0.1',
            port,
            thumbCacheDir: sb.thumbs,
          }),
          /EADDRINUSE|address already in use/i,
        );
      } finally {
        srv.server.closeAllConnections?.();
        await new Promise((resolve) => srv.server.close(resolve));
      }

      return 'widget 401/405/410/404, weak token exit 1 & EADDRINUSE verified';
    },
  },
  {
    id: 'FI-15-T2-02',
    feature: 'FI-15',
    tier: 2,
    title: 'ensureBrandProfile .lock stale-PID & >30s mtime recovery, concurrent lock contention & corrupt JSON',
    tags: ['fi-15', 'sidecar', 'lock', 'concurrency'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-lock');
      const { ensureBrandProfile } = await importSidecar('config.mjs');
      const lockPath = `${sb.configPath}.lock`;

      // 1. Dead PID lock recovery
      fs.writeFileSync(lockPath, '999999\n', 'utf8');
      const rDead = await ensureBrandProfile('LockRecoveryDeadPid', { configPath: sb.configPath, supportRoot: sb.support });
      assert.equal(rDead.created, true);
      assert.equal(fs.existsSync(lockPath), false);

      // 2. Live-looking PID with stale mtime (>30s) recovery
      fs.writeFileSync(lockPath, `${process.pid}\n`, 'utf8');
      const past = new Date(Date.now() - 45_000);
      fs.utimesSync(lockPath, past, past);
      const rStale = await ensureBrandProfile('LockRecoveryStaleMtime', { configPath: sb.configPath, supportRoot: sb.support });
      assert.equal(rStale.created, true);
      assert.equal(fs.existsSync(lockPath), false);

      // 3. Concurrent ensureBrandProfile for distinct brands -> no dropped profiles, distinct ports
      const [c1, c2, c3] = await Promise.all([
        ensureBrandProfile('ConcurrentA', { configPath: sb.configPath, supportRoot: sb.support }),
        ensureBrandProfile('ConcurrentB', { configPath: sb.configPath, supportRoot: sb.support }),
        ensureBrandProfile('ConcurrentC', { configPath: sb.configPath, supportRoot: sb.support }),
      ]);
      const ports = new Set([c1.profile.chromePort, c2.profile.chromePort, c3.profile.chromePort]);
      assert.equal(ports.size, 3);

      // 4. Corrupt JSON fails cleanly with SyntaxError
      fs.writeFileSync(sb.configPath, '{broken json', 'utf8');
      await ctx.assert.throwsAsync(
        () => ensureBrandProfile('AfterCorrupt', { configPath: sb.configPath, supportRoot: sb.support }),
        SyntaxError,
      );

      return 'dead PID + stale mtime lock recovered, 3 concurrent profiles distinct, corrupt JSON rejected';
    },
  },
  {
    id: 'FI-15-T2-03',
    feature: 'FI-15',
    tier: 2,
    title: 'chrome-shim strict port ownership guard (assertOwnProfile) & hijacked port non-termination',
    tags: ['fi-15', 'sidecar', 'chrome-shim', 'security'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-own');
      const { createChromeShim } = await importSidecar('chrome-shim.mjs');
      const ownDir = path.join(sb.support, 'Inchwise', 'sidecar', 'profiles', 'brand-alpha');

      const hijackCases = [
        { name: 'empty-command', cmd: '', expected: /说不清端口/ },
        { name: 'foreign-profile', cmd: `/Chrome --user-data-dir=${path.join(sb.support, 'Inchwise', 'sidecar', 'profiles', 'brand-beta')}`, expected: /不是「测试品牌甲」/ },
        { name: 'prefix-collision', cmd: `/Chrome --user-data-dir=${ownDir}-old --remote-debugging-port=9477`, expected: /不是「测试品牌甲」/ },
        { name: 'missing-user-data-dir', cmd: '/Chrome --remote-debugging-port=9477', expected: /不是「测试品牌甲」/ },
      ];

      for (const hc of hijackCases) {
        let browserCloseCalled = false;
        const shim = createChromeShim(
          { brand: '测试品牌甲', key: 'brand-alpha', chromePort: 9477, userDataDir: ownDir, chromeBin: '/fake/chrome' },
          {
            fetch: async () => ({ ok: true, json: async () => ({ webSocketDebuggerUrl: 'ws://127.0.0.1:9477/mock' }) }),
            processCommand: () => hc.cmd,
            WebSocket: class {
              send(payload) {
                if (String(payload).includes('Browser.close')) browserCloseCalled = true;
              }
            },
          },
        );
        await ctx.assert.throwsAsync(() => shim.launchChrome(), hc.expected, hc.name);
        await shim.shutdownIfLaunched();
        assert.equal(browserCloseCalled, false, `Must never close hijacked port (${hc.name})`);
      }

      return `rejected ${hijackCases.length} hijacked/colliding port commands without closing foreign Chrome`;
    },
  },
  {
    id: 'FI-15-T2-04',
    feature: 'FI-15',
    tier: 2,
    title: 'Windows %APPDATA%\\Inchwise\\sidecar path contract & non-/usr/bin/sips thumbnail fallback boundary',
    tags: ['fi-15', 'sidecar', 'windows', 'thumbnail'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-win');
      const { createWidgetRequestHandler, imageMime, makeThumbnailJPEG } = await importSidecar('widget-server.mjs');
      const { loadConfig, resolveProfileDir } = await importSidecar('config.mjs');

      // 1. Write explicit synthetic config.json using synthetic brand keys (never rely on repo config files)
      fs.writeFileSync(
        sb.configPath,
        JSON.stringify({
          driver: 'direct',
          defaultBrand: '品牌甲',
          profiles: {
            '品牌甲': { key: 'brand-alpha', chromePort: 9455, xHandle: '' },
          },
          web: { host: '127.0.0.1', port: 0, widgetToken: 'win-widget-token-24chars-abcdef' },
        }, null, 2),
        { encoding: 'utf8', mode: 0o600 },
      );

      // Cross-platform supportRoot isolation (Windows APPDATA on win32, INCHWISE_SUPPORT everywhere)
      const resolvedWinStyle = resolveProfileDir('brand-alpha', path.join(sb.appdata));
      assert.equal(resolvedWinStyle, path.join(sb.appdata, 'Inchwise', 'sidecar', 'profiles', 'brand-alpha'));
      const cfgLoaded = loadConfig(sb.configPath, { supportRoot: sb.appdata });
      assert.equal(
        cfgLoaded.profiles['品牌甲'].userDataDir,
        path.join(sb.appdata, 'Inchwise', 'sidecar', 'profiles', 'brand-alpha'),
      );

      // 2. Test /api/widget/img with valid JPEG, valid 8x8 PNG, and unconvertible .webp
      const jpgCover = path.join(sb.workspace, 'cover.jpg');
      fs.writeFileSync(jpgCover, Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46]));
      const pngCover = path.join(sb.workspace, 'cover-8x8.png');
      fs.writeFileSync(pngCover, buildValid8x8Png());
      const webpCover = path.join(sb.workspace, 'cover.webp');
      fs.writeFileSync(webpCover, Buffer.from('RIFFxxxxWEBPVP8 '));

      let activeCover = jpgCover;
      const token = 'win-widget-token-24chars-abcdef';
      const handler = createWidgetRequestHandler({
        config: { web: { widgetToken: token } },
        thumbCacheDir: sb.thumbs,
        getSummary: () => ({ latestEpisode: { coverPath: activeCover } }),
      });

      const server = await new Promise((resolve) => {
        const srv = http.createServer(handler);
        srv.listen(0, '127.0.0.1', () => resolve(srv));
      });

      try {
        const port = server.address().port;

        activeCover = jpgCover;
        const jpgRes = await fetch(`http://127.0.0.1:${port}/api/widget/img?t=${token}`);
        ctx.assert.httpStatus(jpgRes, 200, 'JPEG cover served');
        const jpgBuf = Buffer.from(await jpgRes.arrayBuffer());
        assert.equal(imageMime(jpgBuf), 'image/jpeg');

        activeCover = pngCover;
        const pngRes = await fetch(`http://127.0.0.1:${port}/api/widget/img?t=${token}`);
        ctx.assert.httpStatus(pngRes, 200, '8x8 PNG cover served');
        assert.match(pngRes.headers.get('content-type') || '', /^image\/(jpeg|png)$/);
        const pngBuf = Buffer.from(await pngRes.arrayBuffer());
        assert.ok(imageMime(pngBuf) === 'image/jpeg' || imageMime(pngBuf) === 'image/png', 'Served PNG/JPEG must have valid magic bytes');

        activeCover = webpCover;
        const webpThumb = makeThumbnailJPEG(webpCover, 240, sb.thumbs);
        const webpRes = await fetch(`http://127.0.0.1:${port}/api/widget/img?t=${token}`);
        if (webpThumb === null) {
          ctx.assert.httpStatus(webpRes, 404, 'Unconvertible WebP must return 404, not raw WebP bytes');
        } else {
          ctx.assert.httpStatus(webpRes, 200, 'Converted WebP thumbnail');
          assert.equal(imageMime(Buffer.from(await webpRes.arrayBuffer())), 'image/jpeg');
        }
      } finally {
        server.closeAllConnections?.();
        await new Promise((resolve) => server.close(resolve));
      }

      // Live win32 assertion when running on Windows (e.g. win5090): test real %APPDATA% child-process env resolution
      if (process.platform === 'win32') {
        const configModUrl = pathToFileURL(path.join(SIDECAR_SRC, 'config.mjs')).href;
        const childScript = `import(${JSON.stringify(configModUrl)}).then((m) => { const c = m.loadConfig(); process.stdout.write(JSON.stringify(c.profiles)); });`;
        const winChild = await ctx.sandbox.runCmd(process.execPath, ['-e', childScript], {
          cwd: sb.workspace,
          env: ctx.sandbox.sanitizedChildEnv({
            APPDATA: sb.appdata,
            LOCALAPPDATA: sb.localAppData,
            USERPROFILE: sb.home,
            INCHWISE_SUPPORT: undefined,
            SIDECAR_CONFIG: sb.configPath,
          }),
          timeoutMs: 15000,
        });
        assert.equal(winChild.status, 0, `win32 child loadConfig failed: ${winChild.stderr}`);
        const winProfiles = JSON.parse(winChild.stdout);
        assert.equal(
          winProfiles['品牌甲'].userDataDir,
          path.join(sb.appdata, 'Inchwise', 'sidecar', 'profiles', 'brand-alpha'),
        );
        const thumbRes = makeThumbnailJPEG(pngCover, 240, sb.thumbs);
        if (thumbRes !== null) {
          assert.equal(fs.existsSync(thumbRes), true);
          assert.equal(imageMime(fs.readFileSync(thumbRes)), 'image/jpeg');
        }
      }

      // Behavioral cross-platform fallback test via deps injection (works on darwin & win32)
      const winCalls = [];
      const fakeJpg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01]);
      const winThumbOut = makeThumbnailJPEG(pngCover, 240, path.join(sb.thumbs, 'win32-sim'), {
        platform: 'win32',
        existsSync: () => false,
        execFileSync: (bin, args, opts) => {
          winCalls.push({ bin, args, env: opts?.env });
          if (bin === 'powershell.exe') {
            fs.writeFileSync(opts.env.INCHWISE_THUMB_OUT, fakeJpg);
          }
        },
      });
      assert.ok(winThumbOut && fs.existsSync(winThumbOut), 'win32 simulated thumbnail must succeed via System.Drawing');
      assert.equal(winCalls[0]?.bin, 'powershell.exe');
      assert.ok(String(winCalls[0]?.args?.join(' ') || '').includes('System.Drawing'));

      const linuxCalls = [];
      const linuxThumbOut = makeThumbnailJPEG(webpCover, 240, path.join(sb.thumbs, 'linux-sim'), {
        platform: 'linux',
        existsSync: () => false,
        execFileSync: (bin, args) => {
          linuxCalls.push({ bin, args });
          if (bin === 'ffmpeg') {
            fs.writeFileSync(args[args.length - 1], fakeJpg);
          }
        },
      });
      assert.ok(linuxThumbOut && fs.existsSync(linuxThumbOut), 'non-darwin ffmpeg fallback must succeed');
      assert.equal(linuxCalls[0]?.bin, 'ffmpeg');

      if (ctx.mode === 'app') {
        const wsClean = stripJsComments(fs.readFileSync(path.join(SIDECAR_SRC, 'widget-server.mjs'), 'utf8'));
        const cfgClean = stripJsComments(fs.readFileSync(path.join(SIDECAR_SRC, 'config.mjs'), 'utf8'));
        assert.ok(
          /\bwin32\b/.test(cfgClean) && /\bAPPDATA\b/.test(cfgClean),
          'config.mjs must resolve %APPDATA% on win32 (non-comment code)',
        );
        const makeThumbAndHelpers = extractFunctionAndLocalHelpers(wsClean, [
          'export function makeThumbnailJPEG',
          'function makeThumbnailJPEG',
        ]);
        assert.ok(makeThumbAndHelpers.length > 0, 'widget-server.mjs must export makeThumbnailJPEG');
        const makeThumbCodeOnly = stripJsStringsAndComments(makeThumbAndHelpers);
        assert.ok(
          makeThumbCodeOnly.includes('runWindowsSystemDrawingThumb'),
          'Extracted code (without string literals) must include full cross-platform implementation past deps = {}',
        );
        const crossPlatThumbRe = /\b(?:win32|ffmpeg|magick|sharp|jimp|powershell|System\.Drawing|WIC|Bitmap|pngjs|jpeg-js|canvas|runWindowsSystemDrawingThumb)\b/i;
        assert.ok(
          crossPlatThumbRe.test(makeThumbCodeOnly),
          'widget-server.mjs makeThumbnailJPEG (or its local helpers) must implement cross-platform non-sips thumbnail support in real code',
        );

        // Positive probe: arrow helper with nested call default & helper with semicolon in string default
        const arrowHelperSrc = stripJsComments([
          'export function makeThumbnailJPEG(src, deps = {}) { return helperWithCallDefault(src); }',
          'const helperWithCallDefault = (x = String({ a: 1 })) => { return deps?.ffmpeg ? ffmpeg(x) : null; };',
        ].join('\n'));
        const arrowExtracted = extractFunctionAndLocalHelpers(arrowHelperSrc, ['export function makeThumbnailJPEG']);
        assert.ok(arrowExtracted.includes('helperWithCallDefault') && arrowExtracted.includes('ffmpeg(x)'));
        assert.equal(crossPlatThumbRe.test(stripJsStringsAndComments(arrowExtracted)), true);

        const semiHelperSrc = stripJsComments([
          'export function makeThumbnailJPEG(src, deps = {}) { return helperWithSemi(src); }',
          'function helperWithSemi(sep = "a;b") { return runFfmpeg(sep); }',
          'const runFfmpeg = (arg) => { return ffmpeg(arg); };',
        ].join('\n'));
        const semiExtracted = extractFunctionAndLocalHelpers(semiHelperSrc, ['export function makeThumbnailJPEG']);
        assert.ok(semiExtracted.includes('helperWithSemi') && semiExtracted.includes('runFfmpeg(sep)') && semiExtracted.includes('ffmpeg(arg)'));
        assert.equal(crossPlatThumbRe.test(stripJsStringsAndComments(semiExtracted)), true);

        // Negative probes: empty shell & string/template/comment spoofing must fail after stripping strings & comments
        const shellBody = extractFunctionAndLocalHelpers(
          'export function makeThumbnailJPEG(src, deps = {}) { return null; }',
          ['export function makeThumbnailJPEG'],
        );
        assert.equal(crossPlatThumbRe.test(stripJsStringsAndComments(shellBody)), false, 'Empty shell function must not pass cross-platform thumbnail check');

        const spoofedStub = extractFunctionAndLocalHelpers(
          stripJsComments([
            'export function makeThumbnailJPEG(src, deps = {}) {',
            '  const todo = "TODO: implement win32 ffmpeg later";',
            '  const tpl = `System.Drawing powershell Bitmap ${1 + 1}`;',
            '  // win32 ffmpeg sharp',
            '  return null;',
            '}',
          ].join('\n')),
          ['export function makeThumbnailJPEG'],
        );
        assert.equal(
          crossPlatThumbRe.test(stripJsStringsAndComments(spoofedStub)),
          false,
          'String literal / template / comment spoof must not pass cross-platform thumbnail check',
        );
      }

      return `profileDir=${path.basename(resolvedWinStyle)}, JPEG+PNG+WebP boundary verified (platform=${process.platform})`;
    },
  },
  {
    id: 'FI-15-T2-05',
    feature: 'FI-15',
    tier: 2,
    title: 'Comment scope/traversal/PII redaction, cross-account ambiguity, fuller-file preservation & SIGTERM cleanup',
    tags: ['fi-15', 'sidecar', 'comments', 'ambiguity', 'sigterm'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-ambig');
      const { collectComments, commentFilePath, briefError, writeCommentFile } = await importSidecar('comments.mjs');
      const { resolveTargetBrand, matchAccountId } = await importSidecar('inchwise-bridge.mjs');
      const { openSidecarDB } = await importSidecar('db.mjs');

      // 1. Ambiguity guards (using synthetic brand names)
      const ambigAccounts = [
        { id: 'a1', brand: '星云Alpha', platform: 'B站', enabled: true },
        { id: 'a2', brand: '星云工作室', platform: 'B站', enabled: true },
        { id: 'a3', brand: '品牌X', platform: '抖音', enabled: true },
        { id: 'a4', brand: '品牌X', platform: '抖音', enabled: true },
        { id: 'a5', brand: '晨光Studio', platform: 'B站', enabled: true },
      ];
      assert.equal(resolveTargetBrand(ambigAccounts, '星云'), null, 'Two substring-matching brands must return null');
      assert.equal(resolveTargetBrand(ambigAccounts, '晨光'), '晨光Studio', 'Unique substring match must resolve cleanly');
      assert.equal(matchAccountId(ambigAccounts, '品牌X', '抖音'), null, 'Two enabled accounts on same platform must return null');

      // 2. Path traversal blocked & briefError PII redacted
      const commentsBase = path.join(sb.workspace, 'comments');
      const safePath = commentFilePath(sb.workspace, '../etc', '../../passwd');
      const rel = path.relative(commentsBase, safePath);
      assert.equal(path.dirname(path.dirname(safePath)), commentsBase);
      assert.equal(rel.split(path.sep).includes('..'), false, `Unexpected .. segment in ${rel}`);
      assert.equal(commentFilePath(sb.workspace, '..', '.'), path.join(commentsBase, '__', '_.json'));
      const redacted = briefError(new Error('JSON parse failed: {"author":"绝密昵称","text":"secret"}'));
      assert.equal(redacted.includes('绝密昵称'), false, 'briefError must strip quoted PII');

      // 3. Invalid --work rejected BEFORE drv.ensure() + fuller prior file preserved
      const db = openSidecarDB(sb.dbPath);
      let drvEnsureCalled = false;
      const cfg = {
        inchwiseRoot: sb.workspace,
        chromeBin: path.join(sb.base, 'no-chrome'),
        defaultBrand: '测试品牌',
        profiles: { '测试品牌': { key: 'testbrand', brand: '测试品牌', chromePort: 9488, userDataDir: path.join(sb.support, 'p') } },
      };
      try {
        for (const badWork of ['bilibili:', '视频号:x', 'unknown:1']) {
          await ctx.assert.throwsAsync(
            () => collectComments({
              config: cfg,
              db,
              brand: '测试品牌',
              work: badWork,
              rootOverride: sb.workspace,
              drvFactory: () => ({ async ensure() { drvEnsureCalled = true; }, async close() {} }),
              accounts: [{ id: 'acc_1', brand: '测试品牌', platform: 'B站', enabled: true }],
              works: [],
            }),
            /没认出要拉哪条作品的评论/,
          );
        }
        assert.equal(drvEnsureCalled, false, 'Invalid --work must fail before launching Chrome');

        // Seed fuller prior comment file (3 comments) then simulate empty pull (not closed, total != 0)
        writeCommentFile(sb.workspace, {
          schemaVersion: 'inchwise-comments.v1',
          platform: 'B站',
          accountId: 'acc_1',
          workId: 'BV1keep',
          comments: [{ id: '1', text: 'a' }, { id: '2', text: 'b' }, { id: '3', text: 'c' }],
        });
        const pullRes = await collectComments({
          config: cfg,
          db,
          brand: '测试品牌',
          work: 'B站:BV1keep',
          rootOverride: sb.workspace,
          drvFactory: () => ({ async ensure() {}, async withTab(_u, fn) { return fn({}); }, async close() {} }),
          readers: {
            async bilibili(_d, works, _l, onRead) {
              const empty = { total: 3, comments: [], truncated: true };
              await onRead(works[0], empty);
              return { BV1keep: empty };
            },
          },
          accounts: [{ id: 'acc_1', brand: '测试品牌', platform: 'B站', enabled: true }],
          works: [{ accountId: 'acc_1', works: [{ id: 'BV1keep', title: '保留旧文件', comments: 3 }] }],
        });
        assert.ok(pullRes.platforms.bilibili.errors.some((e) => e.includes('留着上次拉到的')));
        const preserved = JSON.parse(fs.readFileSync(commentFilePath(sb.workspace, 'acc_1', 'BV1keep'), 'utf8'));
        assert.equal(preserved.comments.length, 3);
      } finally {
        db.close();
      }

      // 4. SIGTERM cleanup verification on tracked child process
      const child = ctx.sandbox.spawnTracked(process.execPath, ['-e', 'process.on("SIGTERM", () => process.exit(143)); setInterval(() => {}, 1000);'], {
        cwd: sb.workspace,
        env: sb.env,
      });
      const exitPromise = new Promise((resolve) => child.once('close', (code) => resolve(code)));
      child.kill('SIGTERM');
      const code = await exitPromise;
      assert.ok(code === 143 || code === null);

      return 'ambiguity, traversal, PII scrub, pre-launch --work reject, fuller-file preservation & SIGTERM verified';
    },
  },
];
