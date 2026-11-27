import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const AI_SAMPLES_PATH = path.resolve(__dirname, '..', 'fixtures', 'ai-insights-samples.json');

function readBodyBuffer(req) {
  return new Promise((resolve) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => resolve(Buffer.concat(chunks)));
  });
}

export async function startDeepSeekMock() {
  const samples = JSON.parse(fs.readFileSync(AI_SAMPLES_PATH, 'utf8'));
  const faults = new Map();
  const chatRequests = [];
  const asrRequests = [];

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    const pathname = url.pathname;
    const rawBuf = await readBodyBuffer(req);

    const fault = faults.get(pathname) || faults.get('*') || null;
    if (fault?.delayMs) {
      await new Promise((r) => setTimeout(r, fault.delayMs));
    }
    if (fault?.status) {
      res.writeHead(fault.status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(fault.body || { error: { code: `http_${fault.status}`, message: 'Injected fault' } }));
      return;
    }

    const auth = req.headers.authorization || '';
    if (!auth.startsWith('Bearer ') || auth.length <= 7) {
      res.writeHead(401, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: { code: 'unauthorized', message: 'Missing Bearer key' } }));
      return;
    }

    if (pathname === '/models' && req.method === 'GET') {
      if (fault?.http200Error) {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { code: 'invalid_api_key', message: 'HTTP 200 error payload' } }));
        return;
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({
        object: 'list',
        data: [
          { id: 'deepseek-chat', object: 'model' },
          { id: 'deepseek-flash', object: 'model' },
        ],
      }));
      return;
    }

    if (pathname === '/chat/completions' && req.method === 'POST') {
      let body = {};
      try {
        body = JSON.parse(rawBuf.toString('utf8'));
      } catch {
        res.writeHead(400, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { code: 'bad_json', message: 'Invalid JSON' } }));
        return;
      }
      chatRequests.push(body);

      const finishReason = fault?.finishReason || 'stop';
      const joinedMessages = (body.messages || []).map((m) => String(m.content || '')).join('\n');
      const isBenchmark = joinedMessages.includes('逐字稿') || joinedMessages.includes('5 模块') || joinedMessages.includes('钩子');
      const content = isBenchmark
        ? samples.expectedBenchmarkBreakdown
        : JSON.stringify(samples.expectedInsightJson);

      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({
        id: 'chatcmpl_mock_0001',
        object: 'chat.completion',
        model: body.model || 'deepseek-flash',
        choices: [
          {
            index: 0,
            finish_reason: finishReason,
            message: {
              role: 'assistant',
              content,
            },
          },
        ],
      }));
      return;
    }

    if (pathname === '/v1/tools/asr' && req.method === 'POST') {
      const riffIdx = rawBuf.indexOf(Buffer.from('RIFF', 'ascii'));
      const hasWave = riffIdx !== -1 && rawBuf.subarray(riffIdx + 8, riffIdx + 12).toString('ascii') === 'WAVE';
      asrRequests.push({ bytes: rawBuf.length, validWav: hasWave });
      if (!hasWave) {
        res.writeHead(400, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { code: 'invalid_wav', message: 'Missing RIFF/WAVE header' } }));
        return;
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ text: '大家好，今天我们拆解三个关键指标。' }));
      return;
    }

    res.writeHead(404, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: { code: 'not_found', message: `Unknown path ${pathname}` } }));
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    name: 'deepseek',
    port,
    baseUrl,
    chatRequests,
    asrRequests,
    findPrivacyLeaks(comments = samples.comments) {
      const sensitiveTokens = [];
      for (const c of comments) {
        if (c.author) sensitiveTokens.push(c.author);
        if (c.authorId) sensitiveTokens.push(c.authorId);
        if (c.ip) sensitiveTokens.push(c.ip);
        for (const r of c.replies || []) {
          if (r.author) sensitiveTokens.push(r.author);
          if (r.authorId) sensitiveTokens.push(r.authorId);
          if (r.ip) sensitiveTokens.push(r.ip);
        }
      }
      const leaks = [];
      const serialized = JSON.stringify(chatRequests);
      for (const tok of sensitiveTokens) {
        if (tok && serialized.includes(tok)) leaks.push(tok);
      }
      return leaks;
    },
    setFault(routeOrGlobal, config) {
      faults.set(routeOrGlobal, config);
    },
    clearFaults() {
      faults.clear();
    },
    reset() {
      faults.clear();
      chatRequests.length = 0;
      asrRequests.length = 0;
    },
    close() {
      return new Promise((resolve) => server.close(resolve));
    },
  };
}
