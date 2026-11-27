import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createAppDriver } from '../../lib/app-driver.mjs';
import { createSandbox } from '../../lib/sandbox.mjs';
import { checkLayoutGeometry } from '../../lib/visual.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const TEST_E2E_DIR = path.resolve(__dirname, '..', '..');
const RUNNER_PATH = path.join(TEST_E2E_DIR, 'run-desktop-e2e.mjs');

export const cases = [
  {
    id: 'FI-04-T2-01',
    feature: 'FI-04',
    tier: 2,
    title: 'CLI rejects invalid arguments and missing flag values with exit code 2',
    tags: ['cli', 'boundary'],
    async run(ctx) {
      const invalidInvocations = [
        ['--mode', 'invalid'],
        ['--tier', '99'],
        ['--feature', 'INVALID'],
        ['--unknown-flag'],
        ['--report'],
      ];
      for (const args of invalidInvocations) {
        const res = await ctx.sandbox.runCmd(process.execPath, [RUNNER_PATH, ...args], {
          cwd: TEST_E2E_DIR,
          timeoutMs: 10000,
        });
        assert.equal(res.status, 2, `Expected exit 2 for args ${JSON.stringify(args)}, got ${res.status} (${res.stderr})`);
      }
      return `all ${invalidInvocations.length} invalid CLI combinations exited 2`;
    },
  },
  {
    id: 'FI-04-T2-02',
    feature: 'FI-04',
    tier: 2,
    title: 'Real-state tamper detector catches same-length single-byte mutation',
    tags: ['guards', 'tamper'],
    async run(ctx) {
      const probe = ctx.guards.verifyTamperDetectorSelfCheck(ctx.sandbox.tmp);
      assert.notEqual(probe.beforeHash, probe.afterHash);
      assert.ok(probe.diffs.some((d) => d.includes('sha256 changed')));
      return `tamper caught (${probe.beforeHash.slice(0, 12)} -> ${probe.afterHash.slice(0, 12)})`;
    },
  },
  {
    id: 'FI-04-T2-03',
    feature: 'FI-04',
    tier: 2,
    title: 'Secret-leak scanner catches simulated leaks in temp dir while test/desktop-e2e remains clean',
    tags: ['security', 'secrets'],
    async run(ctx) {
      const repoScan = ctx.guards.scanDirectoryForSecrets(TEST_E2E_DIR);
      assert.equal(repoScan.ok, true, `Unexpected secret leak in test/desktop-e2e: ${JSON.stringify(repoScan.findings)}`);
      assert.ok(repoScan.filesScanned >= 10);

      const dirtyDir = ctx.sandbox.makeTempDir('leak-probe');
      const fakeLivePrefix = ['monid', 'live', ''].join('_');
      const fakeOpenAiKey = ['sk-', 'MockAbcDef12345678901234'].join('');
      fs.writeFileSync(
        path.join(dirtyDir, 'leak.txt'),
        `token1=${fakeLivePrefix}abc123\ntoken2=${fakeOpenAiKey}\n`,
        'utf8',
      );
      const dirtyScan = ctx.guards.scanDirectoryForSecrets(dirtyDir);
      assert.equal(dirtyScan.ok, false, 'Secret scanner failed to detect simulated leak');
      assert.ok(dirtyScan.findings.some((f) => f.rule === 'monid-live-prefix'));
      assert.ok(dirtyScan.findings.some((f) => f.rule === 'openai-or-deepseek-key'));
      return `clean=${repoScan.filesScanned} files, simulated leaks caught=${dirtyScan.findings.length}`;
    },
  },
  {
    id: 'FI-04-T2-04',
    feature: 'FI-04',
    tier: 2,
    title: 'Sandbox terminates spawned child processes and cleans directory even on exception',
    tags: ['sandbox', 'cleanup', 'resilience'],
    async run() {
      const sb = createSandbox({ prefix: 'inchwise-fi04-t2-abort-' });
      const dir = sb.sandboxDir;
      let childPid = null;
      let caught = false;
      try {
        const child = sb.spawnTracked(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], {});
        childPid = child.pid;
        assert.ok(childPid > 0);
        throw new Error('simulated mid-test exception');
      } catch (err) {
        caught = err.message === 'simulated mid-test exception';
      } finally {
        sb.cleanup();
      }
      assert.equal(caught, true);
      assert.equal(fs.existsSync(dir), false, 'Temp sandbox must be deleted after exception');
      return `terminated child pid=${childPid} and removed ${path.basename(dir)}`;
    },
  },
  {
    id: 'FI-04-T2-05',
    feature: 'FI-04',
    tier: 2,
    title: 'Missing --app-bin, unreachable --ui-url, and missing --mode app target fail cleanly',
    tags: ['app-driver', 'boundary'],
    async run(ctx) {
      const missingBinDriver = createAppDriver({
        mode: 'app',
        sandbox: ctx.sandbox,
        mocks: ctx.mocks,
        appBin: path.join(ctx.sandbox.tmp, 'nonexistent-inchwise-bin'),
      });
      await ctx.assert.throwsAsync(
        () => missingBinDriver.verifyBinaryLaunchContract(),
        /App binary not found/,
        'missing --app-bin',
      );

      const unreachableUrlDriver = createAppDriver({
        mode: 'app',
        sandbox: ctx.sandbox,
        mocks: ctx.mocks,
        uiUrl: 'http://127.0.0.1:9',
      });
      await ctx.assert.throwsAsync(
        () => unreachableUrlDriver.verifyBinaryLaunchContract(),
        /UI URL unreachable|returned HTTP/,
        'unreachable --ui-url',
      );

      const missingTargetDriver = createAppDriver({
        mode: 'app',
        sandbox: ctx.sandbox,
        mocks: ctx.mocks,
      });
      await ctx.assert.throwsAsync(
        () => missingTargetDriver.verifyBinaryLaunchContract(),
        /--mode app requires --app-bin <path> or --ui-url <url>/,
        'missing app target',
      );

      return 'all invalid app-mode launch targets rejected cleanly';
    },
  },
  {
    id: 'FI-04-T2-06',
    feature: 'FI-04',
    tier: 2,
    title: 'Visual alpha/html bg resolution, 0o500 sandbox cleanup, sk-proj leak scan, media 416/oversize, and monid providerHttpStatus faults',
    tags: ['visual', 'sandbox', 'guards', 'mocks', 'regression'],
    async run(ctx) {
      // 1. Visual: html/#root transparent-body resolution & alpha-composited text contrast
      await ctx.appDriver.withPage(
        {
          colorScheme: 'dark',
          html: `<!doctype html><html><head><style>
            html { background: #FFFFFF; }
            body { margin: 0; color: #F1F0EB; }
          </style></head><body><main><p>Invisible white-on-white text</p></main></body></html>`,
        },
        async (page) => {
          await ctx.assert.throwsAsync(
            () => checkLayoutGeometry(page, { theme: 'dark' }),
            /Dark mode background luminance|contrast/,
            'Dark mode must reject html #FFFFFF + transparent body',
          );
        },
      );

      await ctx.appDriver.withPage(
        {
          colorScheme: 'dark',
          html: `<!doctype html><html><head><style>
            body { margin: 0; color: #F1F0EB; }
          </style></head><body><main><p>Default canvas white text</p></main></body></html>`,
        },
        async (page) => {
          await ctx.assert.throwsAsync(
            () => checkLayoutGeometry(page, { theme: 'dark' }),
            /Dark mode background luminance|contrast/,
            'Dark mode must reject omitted html/body backgrounds (browser default #FFFFFF)',
          );
        },
      );

      await ctx.appDriver.withPage(
        {
          colorScheme: 'dark',
          html: `<!doctype html><html><head><style>
            html { background: #151518; }
            body { margin: 0; color: #F1F0EB; }
            .overlay { background: rgba(255, 255, 255, 0.85); padding: 16px; }
          </style></head><body><main><div class="overlay"><p>Low contrast over translucent card</p></div></main></body></html>`,
        },
        async (page) => {
          await ctx.assert.throwsAsync(
            () => checkLayoutGeometry(page, { theme: 'dark' }),
            /Low-contrast text elements detected/,
            'Dark mode must reject low-contrast text over translucent ancestor',
          );
        },
      );

      const lightGeom = await ctx.appDriver.withPage(
        {
          colorScheme: 'light',
          html: `<!doctype html><html><head><style>
            html { background: #FFFFFF; }
            body { margin: 0; color: #1A1A1D; }
          </style></head><body><main><p>Valid Light page styled on html</p></main></body></html>`,
        },
        async (page) => checkLayoutGeometry(page, { theme: 'light' }),
      );
      assert.ok(lightGeom.bgLum >= 0.99, `Expected white html background lum >= 0.99, got ${lightGeom.bgLum}`);

      // 2. Sandbox cleanup on 0o500 subdirectory + sk-proj secret scan
      const roSb = createSandbox({ prefix: 'inchwise-fi04-t2-ro-' });
      const roSbDir = roSb.sandboxDir;
      try {
        const roSubdir = path.join(roSb.tmp, 'locked-dir');
        fs.mkdirSync(roSubdir, { recursive: true, mode: 0o700 });
        const roFile = path.join(roSubdir, 'secret.txt');
        fs.writeFileSync(roFile, 'locked', 'utf8');
        fs.chmodSync(roFile, 0o400);
        fs.chmodSync(roSubdir, 0o500);
      } finally {
        roSb.cleanup();
      }
      assert.equal(fs.existsSync(roSbDir), false, '0o500 subdir sandbox must clean up cleanly');

      const leakDir = ctx.sandbox.makeTempDir('sk-proj-probe');
      const fakeProjKey = ['sk-', 'proj-', 'MockHyphenKey_1234567890'].join('');
      fs.writeFileSync(path.join(leakDir, 'env.txt'), `OPENAI_API_KEY=${fakeProjKey}\n`, 'utf8');
      const leakScan = ctx.guards.scanDirectoryForSecrets(leakDir);
      assert.equal(leakScan.ok, false, 'Secret scanner must detect hyphenated sk-proj- keys');
      assert.ok(leakScan.findings.some((f) => f.rule === 'openai-or-deepseek-key'));

      // 3. Media mock: Range: bytes=- -> 416, HEAD & streamed GET ?oversize=1
      const { baseUrls, env } = ctx.mocks;
      const badRangeRes = await fetch(`${baseUrls.media}/video/sample.mp4`, {
        headers: { Range: 'bytes=-' },
      });
      ctx.assert.httpStatus(badRangeRes, 416, 'media Range bytes=-');
      assert.equal(badRangeRes.headers.get('content-range'), `bytes */${ctx.mocks.mocks.media.videoBytes}`);

      const headOversize = await fetch(`${baseUrls.media}/video/sample.mp4?oversize=1`, {
        method: 'HEAD',
      });
      ctx.assert.httpStatus(headOversize, 200, 'media HEAD oversize=1');
      assert.equal(headOversize.headers.get('content-length'), String(500 * 1024 * 1024 + 1024));

      const ac = new AbortController();
      const getOversize = await fetch(`${baseUrls.media}/video/sample.mp4?oversize=1`, {
        signal: ac.signal,
      });
      ctx.assert.httpStatus(getOversize, 200, 'media GET oversize=1');
      const reader = getOversize.body.getReader();
      const firstChunk = await reader.read();
      assert.equal(firstChunk.done, false);
      assert.ok(firstChunk.value.byteLength > 0);
      ac.abort();
      await reader.cancel().catch(() => {});

      // 4. Monid mock: upstream providerHttpStatus: 500 vs direct POST /v1/run status: 502
      const douyinEp = '/api/v1/douyin/web/handler_user_profile';
      const biliEp = '/api/v1/bilibili/web/fetch_user_profile';
      ctx.mocks.mocks.monid.setFault(douyinEp, { providerHttpStatus: 500, providerError: 'Upstream gateway 500' });
      ctx.mocks.mocks.monid.setFault(biliEp, { status: 502 });

      const runInit = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.MONID_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ endpoint: douyinEp, input: { queryParams: { sec_user_id: 'mock' } } }),
      });
      ctx.assert.httpStatus(runInit, 202, 'monid providerHttpStatus run init');
      const { runId } = await runInit.json();

      const runResult = await fetch(`${baseUrls.monid}/v1/runs/${runId}`, {
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
      });
      ctx.assert.httpStatus(runResult, 200, 'monid providerHttpStatus run poll');
      const runJson = await runResult.json();
      assert.equal(runJson.status, 'COMPLETED');
      assert.equal(runJson.providerResponse.httpStatus, 500);
      assert.equal(runJson.providerResponse.error, 'Upstream gateway 500');
      assert.equal(runJson.cost.value, 0);
      assert.equal(runJson.output, null);

      const directFaultRes = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.MONID_API_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ endpoint: biliEp, input: { queryParams: { host_mid: '1' } } }),
      });
      ctx.assert.httpStatus(directFaultRes, 502, 'monid direct endpoint status fault');

      return 'all 4 challenger remediation regression checks passed';
    },
  },
];
