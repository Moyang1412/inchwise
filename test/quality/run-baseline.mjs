import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, renameSync, statSync, utimesSync, writeFileSync } from 'node:fs';
import { once } from 'node:events';
import { createServer } from 'node:net';
import { join } from 'node:path';
import readline from 'node:readline';
import { stateHash } from '../../core/handoff.js';
import { createNotifier } from '../../sidecar/src/feishu.mjs';

const [scratch, output] = process.argv.slice(2);
const binary = join(scratch, 'quality');
const run = (mode, root, args = [], env = process.env) => {
  const start = performance.now();
  const text = execFileSync(binary, [mode, root, ...args.map(String)], { encoding: 'utf8', timeout: 600_000, env });
  const lines = text.trim().split('\n');
  const json = lines.at(-1)?.startsWith('{') && lines.at(-1)?.endsWith('}') ? JSON.parse(lines.at(-1)) : null;
  return { ms: performance.now() - start, json, text };
};
const parse = (path) => JSON.parse(readFileSync(path, 'utf8'));
const status = (root, hashCheck = true) => {
  const disk = parse(join(root, 'state.json'));
  const meta = disk.coreMeta;
  const eventTexts = readFileSync(join(root, 'events.ndjson'), 'utf8').trim().split('\n');
  const events = eventTexts.map((line) => { try { return JSON.parse(line); } catch { return null; } });
  return { title: disk.items[0]?.title ?? null, revision: disk.revision, metaRevision: meta.revision,
    validHash: hashCheck ? stateHash(disk) === meta.stateHash : null, hash: meta.stateHash,
    journal: existsSync(join(root, 'pending-commit.json')), lock: existsSync(join(root, 'state.lock')),
    badEventLines: events.filter((event) => !event).length, events: events.length,
    lastEventHash: events.at(-1)?.afterHash, lastEventRevision: events.at(-1)?.revision,
    distinctEvents: new Set(events.map((event) => event?.id)).size };
};

const rootFor = (name, source) => {
  const path = join(scratch, name);
  mkdirSync(path);
  if (source) for (const file of ['state.json', 'events.ndjson']) copyFileSync(join(source, file), join(path, file));
  return path;
};

async function writer(root, title) {
  const child = spawn(binary, ['write', root, title], { stdio: ['pipe', 'pipe', 'inherit'] });
  const lines = readline.createInterface({ input: child.stdout });
  const result = [];
  lines.on('line', (line) => result.push(line));
  const done = once(child, 'close').then(([code, signal]) => ({ code, signal, value: result.length > 1 ? JSON.parse(result.at(-1)) : null }));
  const timer = setTimeout(() => child.kill('SIGKILL'), 30_000);
  void done.finally(() => clearTimeout(timer));
  const ready = await Promise.race([once(lines, 'line').then(([line]) => line), done.then(() => null)]);
  if (ready !== 'READY') throw new Error(`Writer did not reach READY: ${ready}`);
  return { child, done, go: () => child.stdin.end('go\n') };
}

function observeStage(root, initialInode, initialEventSize) {
  if (!existsSync(join(root, 'state.lock'))) return -1;
  const changed = lstatSync(join(root, 'state.json')).ino !== initialInode;
  const journal = existsSync(join(root, 'pending-commit.json'));
  if (changed) return statSync(join(root, 'events.ndjson')).size > initialEventSize ? 4 : 3;
  if (journal) return 2;
  const backups = join(root, 'backups');
  if (existsSync(backups) && readdirSync(backups).some((name) => !name.startsWith('.'))) return 1;
  return 0;
}

async function killAt(root, target) {
  const inode = lstatSync(join(root, 'state.json')).ino;
  const eventSize = statSync(join(root, 'events.ndjson')).size;
  const attempt = await writer(root, 'quality killed edit');
  if (target === -1) {
    attempt.child.kill('SIGKILL');
  } else {
    attempt.go();
    const deadline = performance.now() + 3000;
    let started = false;
    while (performance.now() < deadline) {
      const stage = observeStage(root, inode, eventSize);
      if (stage >= 0) started = true;
      if (stage >= target && attempt.child.kill('SIGSTOP')) { attempt.child.kill('SIGKILL'); break; }
      if (started && stage === -1) break;
    }
  }
  const exit = await attempt.done;
  const atKill = status(root, false);
  const stage = !atKill.lock ? (atKill.title === 'quality killed edit' ? 'finished' : 'before_lock')
    : atKill.title === 'quality killed edit' ? (atKill.lastEventHash === atKill.hash ? 'event_present' : 'state_replaced')
      : atKill.journal ? 'journal_present'
        : existsSync(join(root, 'backups')) && readdirSync(join(root, 'backups')).some((name) => !name.startsWith('.')) ? 'backup_visible' : 'lock_only';
  const reopened = run('reopen', root).json;
  const after = status(root);
  return { target, stage, signal: exit.signal, atKill, reopened, after,
    lastEditSurvived: after.title === 'quality killed edit' };
}

function sourceFingerprint() {
  const files = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', 'macos', 'sidecar', 'core', 'bin'], { encoding: 'utf8' }).split('\0').filter(Boolean);
  const hash = createHash('sha256');
  for (const file of [...new Set(files)].sort()) {
    hash.update(`${file}\0`);
    if (existsSync(file) && lstatSync(file).isFile()) hash.update(readFileSync(file));
    hash.update('\0');
  }
  return hash.digest('hex');
}

const baseline = { formatVersion: 1, runAt: new Date().toISOString(), platform: process.platform, arch: process.arch,
  macOS: execFileSync('sw_vers', ['-productVersion'], { encoding: 'utf8' }).trim(), node: process.version,
  gitHead: execFileSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8' }).trim(),
  productSourceSha256: sourceFingerprint(),
  scopes: [], reliability: {}, offline: {} };
const starts = new Map();
for (const count of [0, 500, 5000]) {
  console.error(`Measuring fixture size ${count === 0 ? 'seed' : count}`);
  const seed = rootFor(`seed-${count}`);
  run('seed', seed, [count]);
  starts.set(count, seed);
  const verifyBudgetMs = count === 5000 ? 20_000 : 90_000;
  const verifyStart = performance.now();
  const verifyResult = spawnSync(binary, ['verify', rootFor(`verify-${count}`, seed)], {
    encoding: 'utf8', timeout: verifyBudgetMs, killSignal: 'SIGKILL',
  });
  const verify = { ms: performance.now() - verifyStart, budgetMs: verifyBudgetMs, code: verifyResult.status,
    timedOut: verifyResult.error?.code === 'ETIMEDOUT', error: verifyResult.error?.code ?? null,
    report: verifyResult.stdout?.trim() ? JSON.parse(verifyResult.stdout) : null };
  const uiResult = run('ui', rootFor(`ui-${count}`, seed));
  const ui = uiResult.json;
  const perfRoot = rootFor(`perf-${count}`, seed);
  const perf = run('perf', perfRoot).json;
  const finalNativeJsHashMatches = status(perfRoot).validHash;
  const persistRoot = rootFor(`persist-${count}`, seed);
  if (!count) run('seed', persistRoot, [1]);
  const persistMs = run('persist-only', persistRoot).json.ms;
  const cohortUI = count === 5000 ? run('cohort-ui', rootFor('cohort-ui', seed)).json : null;
  baseline.scopes.push({ label: count === 0 ? 'seed' : String(count), verify, ui, persistMs, finalNativeJsHashMatches, cohortUI, ...perf });
  console.error(`Finished ${baseline.scopes.at(-1).label}: verify ${Math.round(verify.ms)} ms; UI process ${Math.round(uiResult.ms)} ms`);
}

const fixture = starts.get(500);
const stress = starts.get(5000);
console.error('Measuring interruption, concurrent writes, permissions and restore');
const killTrials = [];
for (const target of [-1, 0, 1, 2, 3, 4]) {
  for (let trial = 0; trial < (target < 0 ? 1 : 3); trial++) {
    killTrials.push(await killAt(rootFor(`kill-${target}-${trial}`, stress), target));
  }
}
baseline.reliability.killTrials = killTrials;

const race = rootFor('race', stress);
const racers = await Promise.all(['quality writer one', 'quality writer two'].map((title) => writer(race, title)));
const raceBefore = status(race);
racers.forEach((entry) => entry.go());
baseline.reliability.race = { before: raceBefore, writers: await Promise.all(racers.map((entry) => entry.done)), after: status(race) };

const tamper = rootFor('disk-changed-with-same-metadata', fixture);
const tamperWriter = await writer(tamper, 'quality should not overwrite an external change');
const tamperPath = join(tamper, 'state.json');
const externalChange = parse(tamperPath);
externalChange.items[0].title = 'quality external edit with old metadata';
writeFileSync(tamperPath, JSON.stringify(externalChange));
tamperWriter.go();
const tamperExit = await tamperWriter.done;
baseline.reliability.sameMetadataExternalChange = { writer: tamperExit,
  passed: tamperExit.code === 0 && tamperExit.value?.saved === false && tamperExit.value.error?.includes('另一个进程更新') &&
    parse(tamperPath).items[0].title === externalChange.items[0].title };

const denied = rootFor('denied', fixture);
baseline.reliability.denied = { before: status(denied), result: run('denied', denied).json, after: status(denied) };
const deniedEditor = rootFor('denied-editor', fixture);
baseline.reliability.deniedEditor = { before: status(deniedEditor), result: run('denied-editor', deniedEditor).json, after: status(deniedEditor) };
const editor = baseline.reliability.deniedEditor;
editor.storePassed = editor.result.storeSaved === false && Boolean(editor.result.error) && !editor.result.textPersisted &&
  JSON.stringify(editor.before) === JSON.stringify(editor.after);

const partial = rootFor('event-denied', fixture);
const preservedEvents = join(partial, 'saved-events');
const eventFile = join(partial, 'events.ndjson');
const partialWriter = await writer(partial, 'quality event append failure');
renameSync(eventFile, preservedEvents);
mkdirSync(eventFile);
partialWriter.go();
const partialExit = await partialWriter.done;
const blockedEventDir = join(partial, 'blocked-event-dir');
renameSync(eventFile, blockedEventDir);
renameSync(preservedEvents, eventFile);
const partialBefore = status(partial);
const recovered = run('reopen', partial).json;
const firstRecovery = status(partial);
run('reopen', partial);
baseline.reliability.eventDenied = { writer: partialExit, before: partialBefore, recovered, firstRecovery, secondRecovery: status(partial) };
const recoveredEvent = baseline.reliability.eventDenied;
recoveredEvent.passed = partialExit.code === 0 && partialExit.value?.saved === true && partialExit.value.error === null && Boolean(partialExit.value.warning) &&
  partialBefore.journal && partialBefore.validHash && recovered.error === null && recovered.revision === partialBefore.revision &&
  firstRecovery.events === partialBefore.events + 1 && firstRecovery.distinctEvents === firstRecovery.events &&
  !firstRecovery.journal && JSON.stringify(firstRecovery) === JSON.stringify(recoveredEvent.secondRecovery);

const stuck = rootFor('event-still-denied', fixture);
const stuckEvents = join(stuck, 'events.ndjson');
const stuckWriter = await writer(stuck, 'quality durable edit before failed recovery');
renameSync(stuckEvents, join(stuck, 'saved-events'));
mkdirSync(stuckEvents);
stuckWriter.go();
const stuckExit = await stuckWriter.done;
const beforeStuck = parse(join(stuck, 'state.json'));
const stuckReopen = run('reopen', stuck).json;
const afterStuck = parse(join(stuck, 'state.json'));
baseline.reliability.eventStillDenied = { writer: stuckExit, reopened: stuckReopen,
  beforeTitle: beforeStuck.items[0]?.title, beforeRevision: beforeStuck.revision,
  afterTitle: afterStuck.items[0]?.title, afterRevision: afterStuck.revision,
  hashValid: stateHash(afterStuck) === afterStuck.coreMeta.stateHash,
  quarantined: readdirSync(stuck).filter((file) => file.startsWith('corrupt-')).map((file) => parse(join(stuck, file)).items[0]?.title),
  journalRemaining: existsSync(join(stuck, 'pending-commit.json')) };
const stuckEvent = baseline.reliability.eventStillDenied;
stuckEvent.passed = stuckExit.code === 0 && stuckExit.value?.saved === true && stuckExit.value.error === null && Boolean(stuckExit.value.warning) &&
  stuckReopen.error?.includes('操作记录无法写入') === true && stuckReopen.revision === stuckEvent.beforeRevision &&
  stuckEvent.beforeRevision === stuckEvent.afterRevision && stuckEvent.beforeTitle === stuckEvent.afterTitle &&
  stuckReopen.title === stuckEvent.beforeTitle && stuckEvent.hashValid && stuckEvent.quarantined.length === 0 && stuckEvent.journalRemaining;

const backup = rootFor('backup', fixture);
baseline.reliability.backup = { before: status(backup), result: run('backup', backup).json, after: status(backup) };
const retention = rootFor('backup-retention', fixture);
const retentionDirectory = join(retention, 'backups');
mkdirSync(retentionDirectory);
const backupFixture = (name, daysAgo, minute) => {
  const path = join(retentionDirectory, name);
  const modified = new Date();
  modified.setDate(modified.getDate() - daysAgo);
  modified.setHours(12, minute, 0, 0);
  copyFileSync(join(retention, 'state.json'), path);
  utimesSync(path, modified, modified);
};
const recentNames = Array.from({ length: 25 }, (_, index) => `recent-${String(index).padStart(2, '0')}.json`);
recentNames.forEach((name, index) => backupFixture(name, 0, index));
for (const daysAgo of [1, 13, 14]) {
  backupFixture(`day-${daysAgo}-older.json`, daysAgo, 1);
  backupFixture(`day-${daysAgo}-newest.json`, daysAgo, 2);
}
const retained = run('backup-maintenance', retention).json.retained;
const expectedRetained = [...recentNames.slice(5), 'day-1-newest.json', 'day-13-newest.json'].sort();
baseline.reliability.backupRetention = { retained, expectedRetained, passed: JSON.stringify(retained) === JSON.stringify(expectedRetained) };
const corrupt = rootFor('corrupt', backup);
const corruptBackups = join(corrupt, 'backups');
mkdirSync(corruptBackups);
copyFileSync(join(fixture, 'state.json'), join(corruptBackups, 'fixture.json'));
writeFileSync(join(corrupt, 'state.json'), '{invalid');
baseline.reliability.corrupt = { result: run('reopen', corrupt).json, after: status(corrupt), preserved: readdirSync(corrupt).some((file) => file.startsWith('corrupt-')) };

console.error('Measuring offline with mock transport and loopback only');
const server = createServer();
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const { port } = server.address();
server.close();
await once(server, 'close');
const offline = rootFor('offline', fixture);
const offlineBefore = status(offline);
const offlineResult = run('offline', offline, [port]);
baseline.offline.clients = { before: offlineBefore, ...offlineResult.json, after: status(offline),
  requests: offlineResult.text.split('\n').filter((line) => line.startsWith('REQUEST ')) };
const compatible = rootFor('compatible', fixture);
const compatibleBefore = status(compatible);
const contentsBefore = JSON.stringify(parse(join(compatible, 'state.json')).items);
const compatibleResult = run('compatible', compatible, [port], { ...process.env, MEDIA_WORKBENCH_LLM_ENDPOINT: `http://127.0.0.1:${port}/`,
  MEDIA_WORKBENCH_LLM_API_KEY: 'fixture-only', MEDIA_WORKBENCH_LLM_MODEL: 'fixture-only' });
baseline.offline.compatible = { before: compatibleBefore, result: compatibleResult.json, after: status(compatible),
  itemsUnchanged: contentsBefore === JSON.stringify(parse(join(compatible, 'state.json')).items) };
const notificationStart = performance.now();
const notify = createNotifier({ feishuWebhook: `http://127.0.0.1:${port}/` }, { webUrl: 'http://127.0.0.1/' });
const { sent, error } = await notify('fixture', { quiet: true });
baseline.offline.feishu = { ms: performance.now() - notificationStart, sent, error };
baseline.productSourceUnchanged = baseline.productSourceSha256 === sourceFingerprint();
const temporaryOutput = `${output}.${process.pid}.tmp`;
writeFileSync(temporaryOutput, JSON.stringify(baseline, null, 2) + '\n');
renameSync(temporaryOutput, output);
console.log(output);
if (!editor.storePassed || !recoveredEvent.passed || !stuckEvent.passed || !baseline.reliability.sameMetadataExternalChange.passed ||
  !baseline.reliability.backupRetention.passed || baseline.scopes.some((scope) =>
  scope.verify.code !== 0 || scope.verify.report?.issueCount !== 0 || !scope.finalNativeJsHashMatches ||
  scope.after100.backups > 200_000_000 || scope.after100.backupCount > 34)) process.exitCode = 1;
