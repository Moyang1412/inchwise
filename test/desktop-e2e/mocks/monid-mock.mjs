import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { resolveTikHubRoutePayload, TIKHUB_ROUTE_METHODS } from './tikhub-mock.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PAYLOADS_PATH = path.resolve(__dirname, '..', 'fixtures', 'platform-payloads.json');

function readJsonBody(req) {
  return new Promise((resolve) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const text = Buffer.concat(chunks).toString('utf8').trim();
      if (!text) return resolve({});
      try {
        resolve(JSON.parse(text));
      } catch {
        resolve({ _raw: text });
      }
    });
  });
}

export async function startMonidMock() {
  const payloads = JSON.parse(fs.readFileSync(PAYLOADS_PATH, 'utf8'));
  const faults = new Map();
  const runs = new Map();
  const requests = [];
  const runCallCounts = {};
  let totalRunCalls = 0;

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    const pathname = url.pathname;
    const body = req.method === 'POST' ? await readJsonBody(req) : {};

    requests.push({
      method: req.method,
      pathname,
      body,
      auth: req.headers.authorization || null,
    });

    const routeKey = pathname.startsWith('/v1/runs/') ? '/v1/runs/*' : pathname;
    const fault = faults.get(pathname) || faults.get(routeKey) || faults.get('*') || null;
    if (fault?.delayMs) {
      await new Promise((r) => setTimeout(r, fault.delayMs));
    }
    if (fault?.status) {
      res.writeHead(fault.status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(fault.body || { error: { code: `HTTP_${fault.status}`, message: 'Injected fault' } }));
      return;
    }

    const auth = req.headers.authorization || '';
    if (!auth.startsWith('Bearer ') || auth.length <= 7) {
      res.writeHead(401, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: { code: 'UNAUTHORIZED', message: 'Missing Bearer token' } }));
      return;
    }

    if (pathname === '/api/v1/tikhub/user/get_user_info') {
      res.writeHead(404, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: { code: 'NOT_FOUND', message: 'TikHub user info unsupported on Monid' } }));
      return;
    }

    if (pathname === '/v1/auth/whoami' && req.method === 'GET') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ authenticated: true, accountId: payloads.monidWallet.accountId }));
      return;
    }

    if (pathname === '/v1/wallet/balance' && req.method === 'GET') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(payloads.monidWallet));
      return;
    }

    if (pathname === '/v1/discover') {
      if (req.method !== 'POST') {
        res.writeHead(404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { code: 'NOT_FOUND', message: 'Use POST /v1/discover' } }));
        return;
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({
        providers: ['tikhub'],
        endpoints: Object.keys(TIKHUB_ROUTE_METHODS).filter((p) => p !== '/api/v1/tikhub/user/get_user_info'),
      }));
      return;
    }

    if (pathname === '/v1/inspect') {
      if (req.method !== 'POST') {
        res.writeHead(404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { code: 'NOT_FOUND', message: 'Use POST /v1/inspect' } }));
        return;
      }
      const endpoint = body?.endpoint;
      const supported = Boolean(TIKHUB_ROUTE_METHODS[endpoint]) && endpoint !== '/api/v1/tikhub/user/get_user_info';
      res.writeHead(supported ? 200 : 404, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(
        supported
          ? { provider: 'tikhub', endpoint, method: TIKHUB_ROUTE_METHODS[endpoint], schemaVersion: 1 }
          : { error: { code: 'ENDPOINT_NOT_FOUND', message: `Unsupported endpoint ${endpoint}` } },
      ));
      return;
    }

    if (pathname === '/v1/run' && req.method === 'POST') {
      const endpoint = body?.endpoint || '';
      totalRunCalls += 1;
      runCallCounts[endpoint] = (runCallCounts[endpoint] || 0) + 1;

      if (endpoint === '/api/v1/tikhub/user/get_user_info' || !TIKHUB_ROUTE_METHODS[endpoint]) {
        res.writeHead(404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { code: 'ENDPOINT_NOT_FOUND', message: `Unsupported endpoint ${endpoint}` } }));
        return;
      }

      const runId = `run_${crypto.randomBytes(6).toString('hex')}`;
      const queryParams = body?.input?.queryParams || {};
      const inputBody = body?.input?.body || {};
      const endpointFault = faults.get(endpoint) || null;

      if (endpointFault?.delayMs) {
        await new Promise((r) => setTimeout(r, endpointFault.delayMs));
      }

      // Direct POST /v1/run HTTP fault (e.g. setFault(endpoint, { status: 500 }))
      if (
        endpointFault?.status
        && endpointFault.target !== 'provider'
        && endpointFault.inRun !== true
        && endpointFault.providerHttpStatus === undefined
      ) {
        res.writeHead(endpointFault.status, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify(
          endpointFault.body || { error: { code: `HTTP_${endpointFault.status}`, message: 'Injected endpoint fault' } },
        ));
        return;
      }

      const providerHttpStatus = (body?.simulateMissingParam || endpointFault?.simulate422)
        ? 422
        : endpointFault?.providerHttpStatus !== undefined
          ? Number(endpointFault.providerHttpStatus)
          : (endpointFault?.status && (endpointFault.target === 'provider' || endpointFault.inRun === true))
            ? Number(endpointFault.status)
            : 200;

      let terminalPayload;
      if (providerHttpStatus >= 400) {
        terminalPayload = {
          runId,
          status: 'COMPLETED',
          provider: 'tikhub',
          endpoint,
          providerResponse: {
            httpStatus: providerHttpStatus,
            ...(endpointFault?.providerError !== undefined ? { error: endpointFault.providerError } : {}),
          },
          cost: { value: 0, currency: 'USD' },
          output: null,
        };
      } else {
        const rawTikHub = resolveTikHubRoutePayload(payloads, endpoint, queryParams, inputBody, endpointFault);
        const unwrapped = rawTikHub && Object.prototype.hasOwnProperty.call(rawTikHub, 'data')
          ? rawTikHub.data
          : rawTikHub;
        terminalPayload = {
          runId,
          status: 'COMPLETED',
          provider: 'tikhub',
          endpoint,
          providerResponse: { httpStatus: providerHttpStatus },
          cost: { value: 0.002, currency: 'USD' },
          output: unwrapped,
        };
      }

      runs.set(runId, {
        runId,
        endpoint,
        pollCount: 0,
        pollsBeforeComplete: endpointFault?.pollsBeforeComplete ?? fault?.pollsBeforeComplete ?? 1,
        stopped: false,
        terminalPayload,
      });

      res.writeHead(202, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({
        runId,
        status: 'RUNNING',
        provider: 'tikhub',
        endpoint,
      }));
      return;
    }

    const stopMatch = pathname.match(/^\/v1\/runs\/([^/]+)\/stop$/);
    if (stopMatch && req.method === 'POST') {
      const run = runs.get(stopMatch[1]);
      if (!run) {
        res.writeHead(404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { code: 'RUN_NOT_FOUND' } }));
        return;
      }
      run.stopped = true;
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ runId: run.runId, status: 'STOPPED' }));
      return;
    }

    const runMatch = pathname.match(/^\/v1\/runs\/([^/]+)$/);
    if (runMatch && req.method === 'GET') {
      const run = runs.get(runMatch[1]);
      if (!run) {
        res.writeHead(404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { code: 'RUN_NOT_FOUND' } }));
        return;
      }
      if (run.stopped) {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ runId: run.runId, status: 'STOPPED', output: null }));
        return;
      }
      run.pollCount += 1;
      if (run.pollCount < run.pollsBeforeComplete) {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ runId: run.runId, status: 'RUNNING', endpoint: run.endpoint }));
        return;
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(run.terminalPayload));
      return;
    }

    res.writeHead(404, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: { code: 'NOT_FOUND', message: `Unknown route ${pathname}` } }));
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    name: 'monid',
    port,
    baseUrl,
    requests,
    getRunCallCount(endpoint = null) {
      return endpoint ? (runCallCounts[endpoint] || 0) : totalRunCalls;
    },
    /**
     * Configure fault injection for a Monid route ('/v1/run', '/v1/runs/*', '*')
     * or a specific provider endpoint (e.g. '/api/v1/tikhub/...'):
     * - Direct HTTP fault on POST /v1/run (or matching route):
     *     setFault('/v1/run', { status: 500, body, delayMs })
     *     setFault(endpoint, { status: 500 })
     * - Upstream provider fault inside async run (POST /v1/run -> 202 RUNNING,
     *   GET /v1/runs/{runId} -> COMPLETED with providerResponse.httpStatus >= 400,
     *   cost.value: 0, output: null):
     *     setFault(endpoint, { providerHttpStatus: 500, providerError: '...' })
     *     setFault(endpoint, { status: 500, target: 'provider' }) // or { inRun: true }
     *     setFault(endpoint, { simulate422: true })
     */
    setFault(routeOrGlobal, config) {
      faults.set(routeOrGlobal, config);
    },
    clearFaults() {
      faults.clear();
    },
    reset() {
      faults.clear();
      runs.clear();
      requests.length = 0;
      totalRunCalls = 0;
      for (const k of Object.keys(runCallCounts)) delete runCallCounts[k];
    },
    close() {
      return new Promise((resolve) => server.close(resolve));
    },
  };
}
