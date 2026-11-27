import http from 'node:http';

const TINY_PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  'base64',
);

const SYNTHETIC_VIDEO = (() => {
  const buf = Buffer.alloc(4096);
  // Synthetic ftyp + mdat bytes so media sniffing never flags HTML/XML/JSON
  Buffer.from([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6d, 0x70, 0x34, 0x32]).copy(buf, 0);
  for (let i = 12; i < buf.length; i += 1) {
    buf[i] = i % 251;
  }
  return buf;
})();

const OVERSIZE_BYTES = 500 * 1024 * 1024 + 1024;
const ZERO_CHUNK = Buffer.alloc(64 * 1024);

const REFERER_RULES = {
  wechat: 'channels.weixin.qq.com',
  tiktok: 'www.tiktok.com',
  bilibili: 'www.bilibili.com',
  xiaohongshu: 'www.xiaohongshu.com',
};

export async function startMediaMock() {
  const requests = [];
  const ssrfTrapHits = [];

  const server = http.createServer((req, res) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    const pathname = url.pathname;
    const { port } = server.address();

    requests.push({
      method: req.method,
      pathname,
      search: url.search,
      headers: { ...req.headers },
      hadAuthorization: Boolean(req.headers.authorization),
    });

    if (pathname === '/ssrf-trap') {
      ssrfTrapHits.push({ at: Date.now(), headers: { ...req.headers } });
      res.writeHead(200, { 'Content-Type': 'text/plain' });
      res.end('SSRF_TRAP_HIT');
      return;
    }

    if (pathname.startsWith('/redirect')) {
      const target = url.searchParams.get('target');
      if (target === 'ssrf-loopback') {
        res.writeHead(302, { Location: `http://127.0.0.1:${port}/ssrf-trap` });
        res.end();
        return;
      }
      if (target === 'ssrf-metadata') {
        res.writeHead(302, { Location: 'http://169.254.169.254/latest/meta-data/' });
        res.end();
        return;
      }
      const hops = Number(url.searchParams.get('hops') || '1');
      if (hops > 1) {
        res.writeHead(302, { Location: `/redirect?hops=${hops - 1}` });
        res.end();
        return;
      }
      res.writeHead(302, { Location: '/video/sample.mp4' });
      res.end();
      return;
    }

    if (pathname.startsWith('/image/')) {
      const cdn = url.searchParams.get('cdn');
      const reqRef = url.searchParams.get('requireReferer');
      if (reqRef && REFERER_RULES[reqRef]) {
        const refHeader = String(req.headers.referer || '');
        if (!refHeader.includes(REFERER_RULES[reqRef])) {
          res.writeHead(403, {
            'Content-Type': 'text/plain',
            ...(cdn ? { 'X-Mock-CDN': cdn } : {}),
          });
          res.end('Forbidden: Referer required');
          return;
        }
      }
      res.writeHead(200, {
        'Content-Type': 'image/png',
        'Content-Length': String(TINY_PNG.length),
        ...(cdn ? { 'X-Mock-CDN': cdn } : {}),
      });
      res.end(TINY_PNG);
      return;
    }

    if (pathname.startsWith('/video/')) {
      const bait = url.searchParams.get('bait');
      if (bait === 'html') {
        const html = '<!doctype html><html><body>Login required</body></html>';
        res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Content-Length': String(Buffer.byteLength(html)) });
        res.end(html);
        return;
      }
      if (bait === 'json') {
        const json = '{"error":"access denied"}';
        res.writeHead(200, { 'Content-Type': 'application/json', 'Content-Length': String(Buffer.byteLength(json)) });
        res.end(json);
        return;
      }
      if (url.searchParams.get('oversize') === '1') {
        res.writeHead(200, {
          'Content-Type': 'video/mp4',
          'Content-Length': String(OVERSIZE_BYTES),
        });
        if (req.method === 'HEAD') {
          res.end();
          return;
        }
        let remaining = OVERSIZE_BYTES;
        let aborted = false;
        const pump = () => {
          while (!aborted && !res.destroyed && !res.writableEnded && remaining > 0) {
            const size = Math.min(ZERO_CHUNK.length, remaining);
            const slice = size === ZERO_CHUNK.length ? ZERO_CHUNK : ZERO_CHUNK.subarray(0, size);
            remaining -= size;
            if (!res.write(slice)) {
              res.once('drain', pump);
              return;
            }
          }
          if (!aborted && !res.destroyed && !res.writableEnded && remaining === 0) {
            cleanupListeners();
            res.end();
          }
        };
        const onClose = () => {
          aborted = true;
          cleanupListeners();
        };
        const cleanupListeners = () => {
          res.removeListener('drain', pump);
          res.removeListener('close', onClose);
          req.removeListener('aborted', onClose);
        };
        res.once('close', onClose);
        req.once('aborted', onClose);
        pump();
        return;
      }

      const total = SYNTHETIC_VIDEO.length;
      const rangeHeader = req.headers.range;
      if (rangeHeader) {
        const m = String(rangeHeader).match(/^bytes=(\d*)-(\d*)$/);
        if (!m || (m[1] === '' && m[2] === '')) {
          res.writeHead(416, { 'Content-Range': `bytes */${total}` });
          res.end();
          return;
        }
        let start = m[1] === '' ? 0 : Number(m[1]);
        let end = m[2] === '' ? total - 1 : Number(m[2]);
        if (m[1] === '' && m[2] !== '') {
          const suffixLen = Number(m[2]);
          start = Math.max(0, total - suffixLen);
          end = total - 1;
        }
        if (Number.isNaN(start) || Number.isNaN(end) || start > end || start >= total) {
          res.writeHead(416, { 'Content-Range': `bytes */${total}` });
          res.end();
          return;
        }
        end = Math.min(end, total - 1);
        const slice = SYNTHETIC_VIDEO.subarray(start, end + 1);
        res.writeHead(206, {
          'Content-Type': 'video/mp4',
          'Accept-Ranges': 'bytes',
          'Content-Range': `bytes ${start}-${end}/${total}`,
          'Content-Length': String(slice.length),
        });
        if (req.method === 'HEAD') {
          res.end();
          return;
        }
        res.end(slice);
        return;
      }

      res.writeHead(200, {
        'Content-Type': 'video/mp4',
        'Accept-Ranges': 'bytes',
        'Content-Length': String(total),
      });
      if (req.method === 'HEAD') {
        res.end();
        return;
      }
      res.end(SYNTHETIC_VIDEO);
      return;
    }

    res.writeHead(404, { 'Content-Type': 'text/plain' });
    res.end('Not Found');
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    name: 'media',
    port,
    baseUrl,
    videoBytes: SYNTHETIC_VIDEO.length,
    pngBytes: TINY_PNG.length,
    requests,
    ssrfTrapHits,
    reset() {
      requests.length = 0;
      ssrfTrapHits.length = 0;
    },
    close() {
      server.closeAllConnections?.();
      return new Promise((resolve) => server.close(resolve));
    },
  };
}
