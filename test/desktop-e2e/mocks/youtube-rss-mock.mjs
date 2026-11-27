import http from 'node:http';

const CHANNEL_ID_RE = /^UC[A-Za-z0-9_-]{10,64}$/;

function buildEntries(channelId) {
  const entries = [];
  for (let i = 0; i < 15; i += 1) {
    const isShort = i % 3 === 0;
    const videoId = isShort ? `ShtMock${String(i + 1).padStart(4, '0')}` : `VidMock${String(i + 1).padStart(4, '0')}`;
    const day = String(26 - i).padStart(2, '0');
    const published = `2026-11-${day}T09:00:00+00:00`;
    const href = isShort
      ? `https://www.youtube.com/shorts/${videoId}`
      : `https://www.youtube.com/watch?v=${videoId}`;
    const views = 1000 + i * 250;
    const likes = 50 + i * 15;
    entries.push(`  <entry>
    <id>yt:video:${videoId}</id>
    <yt:videoId>${videoId}</yt:videoId>
    <yt:channelId>${channelId}</yt:channelId>
    <title>Mock RSS Entry ${i + 1}${isShort ? ' #shorts' : ''}</title>
    <link rel="alternate" href="${href}"/>
    <published>${published}</published>
    <media:group>
      <media:title>Mock RSS Entry ${i + 1}</media:title>
      <media:thumbnail url="https://i1.ytimg.com/vi/${videoId}/hqdefault.jpg"/>
      <media:community>
        <media:starRating count="${likes}"/>
        <media:statistics views="${views}"/>
      </media:community>
    </media:group>
  </entry>`);
  }
  return entries.join('\n');
}

function buildAtomFeed(channelId, doctype = '', extraText = '') {
  return `<?xml version="1.0" encoding="UTF-8"?>
${doctype}
<feed xmlns:yt="http://www.youtube.com/xml/schemas/2015"
      xmlns:media="http://search.yahoo.com/mrss/"
      xmlns="http://www.w3.org/2005/Atom">
  <title>MockCreatorYT${extraText}</title>
${buildEntries(channelId)}
</feed>
`;
}

export async function startYouTubeRssMock() {
  const requests = [];
  const xxeCallbackHits = [];
  let overrideMode = null;

  const server = http.createServer((req, res) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    requests.push({ method: req.method, pathname: url.pathname, search: url.search });

    if (url.pathname.startsWith('/xxe-callback/')) {
      xxeCallbackHits.push({ path: url.pathname, at: Date.now() });
      res.writeHead(200, { 'Content-Type': 'text/plain' });
      res.end('XXE_CALLBACK_RECORDED');
      return;
    }

    if (url.pathname !== '/feeds/videos.xml') {
      res.writeHead(404, { 'Content-Type': 'text/plain' });
      res.end('Not Found');
      return;
    }

    const channelId = url.searchParams.get('channel_id') || '';
    if (!CHANNEL_ID_RE.test(channelId)) {
      res.writeHead(400, { 'Content-Type': 'text/plain' });
      res.end('Invalid channel_id');
      return;
    }

    const mode = url.searchParams.get('mode') || overrideMode || 'valid';
    const { port } = server.address();

    if (mode === 'xxe-file') {
      const xml = buildAtomFeed(
        channelId,
        '<!DOCTYPE feed [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>',
        ' &xxe;',
      );
      res.writeHead(200, { 'Content-Type': 'application/atom+xml; charset=utf-8' });
      res.end(xml);
      return;
    }

    if (mode === 'xxe-ssrf') {
      const xml = buildAtomFeed(
        channelId,
        `<!DOCTYPE feed [<!ENTITY xxe SYSTEM "http://127.0.0.1:${port}/xxe-callback/ssrf">]>`,
        ' &xxe;',
      );
      res.writeHead(200, { 'Content-Type': 'application/atom+xml; charset=utf-8' });
      res.end(xml);
      return;
    }

    if (mode === 'billion-laughs') {
      const xml = buildAtomFeed(
        channelId,
        `<!DOCTYPE feed [
  <!ENTITY lol "lol">
  <!ENTITY lol2 "&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;">
  <!ENTITY lol3 "&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;">
]>`,
        ' &lol3;',
      );
      res.writeHead(200, { 'Content-Type': 'application/atom+xml; charset=utf-8' });
      res.end(xml);
      return;
    }

    if (mode === 'oversize-2mb') {
      const base = buildAtomFeed(channelId);
      const padBytes = 2 * 1024 * 1024 + 8192 - Buffer.byteLength(base, 'utf8');
      const padded = base.replace('</feed>', `<!-- ${'A'.repeat(Math.max(1024, padBytes))} -->\n</feed>`);
      res.writeHead(200, { 'Content-Type': 'application/atom+xml; charset=utf-8' });
      res.end(padded);
      return;
    }

    res.writeHead(200, { 'Content-Type': 'application/atom+xml; charset=utf-8' });
    res.end(buildAtomFeed(channelId));
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    name: 'youtubeRss',
    port,
    baseUrl,
    requests,
    xxeCallbackHits,
    setMode(mode) {
      overrideMode = mode;
    },
    reset() {
      overrideMode = null;
      requests.length = 0;
      xxeCallbackHits.length = 0;
    },
    close() {
      return new Promise((resolve) => server.close(resolve));
    },
  };
}
