import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { FIXTURES_DIR, PROJECT_ROOT, runCmd } from './harness.mjs';

const VALID_8X8_PNG_B64 = 'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAADElEQVQYV2NkYGD4DwABBAEAf4lX2gAAAABJRU5ErkJggg==';

let sandboxSeq = 0;

function readJSON(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

export function createSidecarSandbox(ctx, {
  baseConfig = null,
  stubAccounts = readJSON(path.join(FIXTURES_DIR, 'stub-accounts.json')),
  stubWidgetSummary = readJSON(path.join(FIXTURES_DIR, 'stub-widget-summary.json')),
  stubWorks = { ok: true, accounts: [] },
  includeCoverPng = true,
  widgetToken = 'e2e-sandbox-widget-token-32chars-01',
  missingInchwiseBin = false,
  extraConfig = {},
} = {}) {
  sandboxSeq += 1;
  const dir = path.join(ctx.stubsDir, `sidecar-sandbox-${sandboxSeq}`);
  const homeDir = path.join(dir, 'home');
  const supportDir = path.join(dir, 'support');
  const workspaceDir = path.join(dir, 'workspace');
  const thumbCacheDir = path.join(dir, 'thumbs');
  const dbPath = path.join(dir, 'hub.db');
  const configPath = path.join(dir, 'config.json');
  const invocationsPath = path.join(dir, 'stub-invocations.ndjson');
  const stubBinPath = path.join(dir, 'stub-inchwise.mjs');
  const coverPath = path.join(dir, 'cover.png');

  for (const d of [dir, homeDir, path.join(homeDir, 'Library', 'Application Support'), supportDir, workspaceDir, thumbCacheDir]) {
    fs.mkdirSync(d, { recursive: true, mode: 0o700 });
  }

  const summaryPayload = structuredClone(stubWidgetSummary);
  if (includeCoverPng) {
    fs.writeFileSync(coverPath, Buffer.from(VALID_8X8_PNG_B64, 'base64'));
    if (summaryPayload.latestEpisode && !summaryPayload.latestEpisode.coverPath) {
      summaryPayload.latestEpisode.coverPath = coverPath;
    }
  }

  const accountsFile = path.join(dir, 'stub-accounts.json');
  const summaryFile = path.join(dir, 'stub-widget-summary.json');
  const worksFile = path.join(dir, 'stub-works.json');
  fs.writeFileSync(accountsFile, JSON.stringify(stubAccounts, null, 2), 'utf8');
  fs.writeFileSync(summaryFile, JSON.stringify(summaryPayload, null, 2), 'utf8');
  fs.writeFileSync(worksFile, JSON.stringify(stubWorks, null, 2), 'utf8');

  const stubScript = `#!/usr/bin/env node
import fs from 'node:fs';
const args = process.argv.slice(2);
fs.appendFileSync(${JSON.stringify(invocationsPath)}, JSON.stringify({ ts: new Date().toISOString(), args }) + '\\n');
const idx = args.indexOf('--export');
if (idx >= 0) {
  const target = args[idx + 1];
  if (target === 'accounts') {
    process.stdout.write(fs.readFileSync(${JSON.stringify(accountsFile)}, 'utf8'));
    process.exit(0);
  }
  if (target === 'widget-summary') {
    process.stdout.write(fs.readFileSync(${JSON.stringify(summaryFile)}, 'utf8'));
    process.exit(0);
  }
  if (target === 'account-works') {
    process.stdout.write(fs.readFileSync(${JSON.stringify(worksFile)}, 'utf8'));
    process.exit(0);
  }
  process.stderr.write('Unknown --export target: ' + String(target) + '\\n');
  process.exit(2);
}
if (args.includes('--seed-extended-accounts')) {
  process.stdout.write(JSON.stringify({ ok: true, added: 0, total: 4 }) + '\\n');
  process.exit(0);
}
if (args[0] === 'account' && args[1] === 'snapshot' && args[2] === 'add') {
  const getFlag = (k) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : ''; };
  const source = getFlag('--source');
  if (source.startsWith('browser:') && !/^browser:[a-z0-9-]{1,40}$/.test(source)) {
    process.stdout.write(JSON.stringify({ ok: false, error: 'invalid browser source' }) + '\\n');
    process.exit(1);
  }
  process.stdout.write(JSON.stringify({
    ok: true,
    dryRun: args.includes('--dry-run'),
    status: source.startsWith('agent:') ? 'pending' : 'active',
    unchanged: false,
    snapshot: {
      accountId: getFlag('--account'),
      date: getFlag('--date'),
      followers: Number(getFlag('--followers') || 0),
      source,
    },
  }) + '\\n');
  process.exit(0);
}
process.stderr.write('Unsupported stub invocation: ' + args.join(' ') + '\\n');
process.exit(2);
`;
  fs.writeFileSync(stubBinPath, stubScript, { mode: 0o755 });

  let sourceConfig = baseConfig;
  if (!sourceConfig) {
    sourceConfig = readJSON(ctx.isolatedSidecarConfig);
  }
  const effectiveBin = missingInchwiseBin ? path.join(dir, 'nonexistent-inchwise-bin') : stubBinPath;
  const mergedConfig = {
    ...sourceConfig,
    ...extraConfig,
    inchwiseBin: effectiveBin,
    inchwiseRoot: workspaceDir,
    chromeBin: path.join(dir, 'nonexistent-chrome-bin'),
    web: {
      host: '127.0.0.1',
      port: 0,
      ...(sourceConfig.web || {}),
      ...(extraConfig.web || {}),
      widgetToken,
    },
  };
  fs.writeFileSync(configPath, JSON.stringify(mergedConfig, null, 2), { mode: 0o600 });

  const env = {
    ...ctx.childEnv,
    HOME: homeDir,
    INCHWISE_SUPPORT: supportDir,
    SIDECAR_CONFIG: configPath,
    SIDECAR_DB: dbPath,
    INCHWISE_ROOT: workspaceDir,
    INCHWISE_BIN: effectiveBin,
  };

  return {
    dir,
    homeDir,
    supportDir,
    workspaceDir,
    thumbCacheDir,
    dbPath,
    configPath,
    invocationsPath,
    stubBinPath: effectiveBin,
    coverPath,
    widgetToken,
    env,
    readInvocations() {
      if (!fs.existsSync(invocationsPath)) return [];
      return fs.readFileSync(invocationsPath, 'utf8')
        .split('\n')
        .filter(Boolean)
        .map((line) => JSON.parse(line));
    },
  };
}

export function occupyEphemeralPort(host = '127.0.0.1', preferredPort = 0) {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.once('error', reject);
    server.listen(preferredPort, host, () => {
      const addr = server.address();
      const port = typeof addr === 'object' && addr ? addr.port : preferredPort;
      resolve({
        server,
        port,
        close: () => new Promise((res) => server.close(() => res())),
      });
    });
  });
}

export async function runSidecarHub(sandbox, hubArgs = [], { timeoutMs = 30000, env } = {}) {
  return runCmd(
    process.execPath,
    [path.join(PROJECT_ROOT, 'sidecar', 'src', 'hub.mjs'), ...hubArgs],
    { cwd: path.join(PROJECT_ROOT, 'sidecar'), env: env || sandbox.env, timeoutMs }
  );
}

let evalSeq = 0;

export async function runSidecarNodeEval(sandbox, code, { timeoutMs = 30000, env } = {}) {
  evalSeq += 1;
  const scriptPath = path.join(sandbox.dir, `eval-${evalSeq}.mjs`);
  fs.writeFileSync(scriptPath, code, 'utf8');
  return runCmd(
    process.execPath,
    [scriptPath],
    { cwd: path.join(PROJECT_ROOT, 'sidecar'), env: env || sandbox.env, timeoutMs }
  );
}
