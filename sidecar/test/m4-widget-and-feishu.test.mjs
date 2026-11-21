import { execFileSync } from 'node:child_process';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { isExecutableFile, loadConfig } from '../src/config.mjs';
import { formatCohortCardText, formatDailyTelemetryText, toFeishuCard } from '../src/feishu.mjs';
import { startWidgetServer, timingSafeTokenEqual } from '../src/widget-server.mjs';

test('Feishu cards cover awaiting_user, login-expired, schedule-mismatch, pending-queued, and cohort-review', () => {
  const cAwait = toFeishuCard('👉 评论区网络\n视频号：待你点发布（已核对定时）', { brand: '墨点实验室' });
  assert.equal(cAwait.header.template, 'orange');
  assert.match(cAwait.header.title.content, /\[墨点实验室\]/);

  const cExpire = toFeishuCard('🔑 视频号登录过期，请扫码', { brand: '莫扬' });
  assert.match(cExpire.header.title.content, /\[莫扬\]/);

  const cDrift = toFeishuCard('⚠️ 定时偏差超过 60s', { brand: '墨点实验室' });
  assert.equal(cDrift.header.template, 'yellow');

  const dailyTxt = formatDailyTelemetryText({ brand: '墨点实验室', followersQueued: 7, proposalsCount: 2, recordCount: 6 });
  const cPending = toFeishuCard(dailyTxt, { brand: '墨点实验室' });
  assert.equal(cPending.header.template, 'purple');
  assert.match(cPending.elements[0].content, /粉丝待审快照：7 条/);
  const brandCard = toFeishuCard('', { webUrl: 'https://example.invalid/widget' });
  assert.equal(brandCard.header.title.content, '积微侧车');
  assert.equal(brandCard.elements.at(-1).actions[0].text.content, '打开积微小组件看板');

  const cohortTxt = formatCohortCardText({
    episode: {
      title: '评论区网络',
      brand: '墨点实验室',
      headline: 'D+1: 4500',
      buckets: [{ bucket: 'D+1', currentViews: 4500, peerTitle: '上期', viewsRatio: 1.5 }],
    },
  });
  const cCohort = toFeishuCard(cohortTxt, { brand: '墨点实验室' });
  assert.equal(cCohort.header.template, 'purple');
  assert.match(cCohort.elements[0].content, /1\.50x/);
});

test('timingSafeTokenEqual handles unequal lengths cleanly', () => {
  assert.equal(timingSafeTokenEqual('secret-token-123', 'secret-token-123'), true);
  assert.equal(timingSafeTokenEqual('secret-token-123', 'short'), false);
  assert.equal(timingSafeTokenEqual('', ''), false);
});

test('Read-only Widget HTTP server enforces token auth, rejects writes, serves dual-brand active data & sips thumbnail', async (t) => {
  const cfg = loadConfig();
  if (!isExecutableFile(cfg.cutloomBin)) {
    t.skip('Build Inchwise or set CUTLOOM_BIN to run the native widget integration');
    return;
  }

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cutloom-m4-widget-'));
  const isolatedRoot = path.join(tmp, 'root');
  const epDir = path.join(tmp, 'ep62');
  fs.mkdirSync(path.join(epDir, 'out'), { recursive: true });

  // Synthesize a valid 64x48 PNG using sips/Canvas or minimal PNG header
  const pngPath = path.join(epDir, 'out', '封面_横版_16x9.png');
  // 1x1 transparent PNG bytes valid for sips resize/thumbnail test
  const validPngB64 = 'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAADElEQVQYV2NkYGD4DwABBAEAf4lX2gAAAABJRU5ErkJggg==';
  fs.writeFileSync(pngPath, Buffer.from(validPngB64, 'base64'));
  fs.writeFileSync(path.join(epDir, 'out', '成片.mp4'), Buffer.from('00000018ftypisom'));
  fs.writeFileSync(path.join(epDir, '说明.md'), `# 62《小组件测试》\n## 发布文案\n**B站**\n- 标题：\`小组件标题\`\n- 简介：\`正文\`\n`);

  const token = 'test-readonly-widget-token-xyz';
  let serverObj = null;

  try {
    execFileSync(cfg.cutloomBin, ['--create-item', '--title', '占位', '--root', isolatedRoot]);
    const impRaw = execFileSync(cfg.cutloomBin, ['--import-vk-episode', epDir, '--root', isolatedRoot], { encoding: 'utf8' });
    const epItemId = JSON.parse(impRaw).itemId;
    assert.ok(epItemId, 'expected imported ep62 itemId');

    // Add ACTIVE follower snapshots for both brands AND one PENDING snapshot that must NOT appear. 「今日」 compares
    // today with yesterday, so the dates are this machine's real today and yesterday.
    const localDay = (offset) => {
      const d = new Date();
      d.setDate(d.getDate() + offset);
      return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    };
    const [yesterday, today] = [localDay(-1), localDay(0)];
    execFileSync(cfg.cutloomBin, ['account', 'snapshot', 'add', '--account', 'acct_modian_bilibili', '--date', yesterday, '--followers', '12000', '--source', 'manual', '--root', isolatedRoot]);
    execFileSync(cfg.cutloomBin, ['account', 'snapshot', 'add', '--account', 'acct_modian_bilibili', '--date', today, '--followers', '12345', '--source', 'manual', '--root', isolatedRoot]);
    execFileSync(cfg.cutloomBin, ['account', 'snapshot', 'add', '--account', 'acct_moyang_bilibili', '--date', localDay(-3), '--followers', '4500', '--source', 'manual', '--root', isolatedRoot]);
    execFileSync(cfg.cutloomBin, ['account', 'snapshot', 'add', '--account', 'acct_moyang_bilibili', '--date', today, '--followers', '4567', '--source', 'manual', '--root', isolatedRoot]);
    execFileSync(cfg.cutloomBin, ['account', 'snapshot', 'add', '--account', 'acct_modian_youtube', '--date', today, '--followers', '999999', '--source', 'agent:maitian-chrome', '--root', isolatedRoot]);

    // Add active published metric so latestEpisode shows coverPath
    execFileSync(cfg.cutloomBin, ['--bind-release', epItemId, 'B站', 'https://www.bilibili.com/video/BV1w4', '--root', isolatedRoot]);
    execFileSync(cfg.cutloomBin, ['--record-metric', epItemId, 'B站', '6500', '320', '12', '8', '45', '--root', isolatedRoot]);

    const testCfg = {
      ...cfg,
      web: { ...cfg.web, name: undefined, host: '127.0.0.1', port: 0, widgetToken: token },
    };
    serverObj = await startWidgetServer({
      config: testCfg,
      rootOverride: isolatedRoot,
      thumbCacheDir: path.join(tmp, 'thumbs'),
    });

    const base = serverObj.url;

    // 1. Write method rejected (405)
    const postRes = await fetch(`${base}/api/widget?t=${token}`, { method: 'POST', body: '{}' });
    assert.equal(postRes.status, 405);

    // 2. Wrong token rejected (401)
    const unauth = await fetch(`${base}/api/widget?t=wrong`);
    assert.equal(unauth.status, 401);

    // 3. Valid GET /api/widget returns active multi-brand totals ONLY (12345 + 4567 = 16912, NOT +999999)
    const okRes = await fetch(`${base}/api/widget?t=${token}`);
    assert.equal(okRes.status, 200);
    const data = await okRes.json();
    assert.equal(data.activeOnly, true);
    assert.equal(data.name, '积微');
    assert.equal(data.totalFollowers, 16912);
    assert.equal(data.siteConversion, null);
    const modian = data.brands.find((b) => b.brand === '墨点实验室');
    const moyang = data.brands.find((b) => b.brand === '莫扬');
    assert.equal(modian.totalFollowers, 12345);
    assert.equal(modian.todayDelta, 345);
    assert.equal(moyang.totalFollowers, 4567);
    // Three days since the last count is not 「今日」, and there's no count from a week back.
    assert.equal(moyang.todayDelta, null);
    assert.equal(moyang.weekDelta, null);
    assert.equal(data.latestEpisode.totalViews, 6500);
    assert.equal(data.latestEpisode.coverPath, undefined);
    assert.equal(data.latestEpisode.hasCover, true);

    // 4. /api/widget/img returns valid thumbnail bytes
    const imgRes = await fetch(`${base}/api/widget/img?t=${token}&w=240`);
    assert.equal(imgRes.status, 200);
    const imgBuf = Buffer.from(await imgRes.arrayBuffer());
    assert.ok(imgBuf.length > 50);

    // 5. No code is served for the phone to download and run; the install page carries the whole widget instead.
    const codeRes = await fetch(`${base}/api/widget/code?t=${token}`);
    assert.equal(codeRes.status, 410);

    // 6. /widget returns installer HTML
    const pageRes = await fetch(`${base}/widget?t=${token}`);
    assert.equal(pageRes.status, 200);
    const html = await pageRes.text();
    assert.match(html, /<title>积微 iPhone 小组件安装<\/title>/);
    assert.match(html, /积微双品牌只读小组件/);
    assert.match(html, /「积微看板」/);
    const embedded = JSON.parse(html.match(/const code = (".*?");\n/s)[1]);
    assert.match(embedded, /Script\.complete\(\)/);
    assert.ok(!embedded.includes('__WIDGET_TOKEN__') && !embedded.includes('/api/widget/code') && !embedded.includes('AsyncFunction'));
    const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
    assert.equal(typeof new AsyncFunction(embedded), 'function');

    // 7. Weak tokens can't start the gateway, whichever entry point is used.
    await assert.rejects(startWidgetServer({ config: { ...testCfg, web: { ...testCfg.web, widgetToken: 'short' } } }), /至少 24 位/);
  } finally {
    if (serverObj?.server) await new Promise((r) => serverObj.server.close(r));
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});
