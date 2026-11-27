import assert from 'node:assert/strict';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const REPO_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..', '..', '..');
const SIDECAR_SRC = path.join(REPO_ROOT, 'sidecar', 'src');

async function importSidecar(rel) {
  return import(pathToFileURL(path.join(SIDECAR_SRC, rel)).href);
}

const REGEX_PREV_KEYWORDS = new Set([
  'return', 'throw', 'case', 'default', 'typeof', 'void', 'delete',
  'in', 'instanceof', 'new', 'yield', 'await', 'else', 'do', 'of',
]);
const REGEX_PREV_PUNCT = new Set(['(', '[', '{', ',', ';', ':', '?', '=', '!', '&', '|', '^', '~', '+', '-', '*', '/', '%', '<', '>']);

export function stripJsComments(source) {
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
    } else if (state === 'single' || state === 'double' || state === 'template') {
      if (state === 'template' && ch === '$' && next === '{') {
        out += '${';
        stack.push('template');
        state = 'code';
        exprStart = true;
        i += 2;
        continue;
      }
      out += ch;
      if (ch === '\\' && i + 1 < source.length) {
        out += source[i + 1];
        i += 2;
        continue;
      }
      if ((state === 'single' && ch === "'") || (state === 'double' && ch === '"') || (state === 'template' && ch === '`')) {
        state = 'code';
        exprStart = false;
      }
      i += 1;
    }
  }
  return out;
}

function appendWeChatToken(rawUrl, token) {
  if (!rawUrl || !token) return rawUrl;
  const sep = rawUrl.includes('?') ? '&' : '?';
  return `${rawUrl}${sep}token=${encodeURIComponent(token)}`;
}

function isWeChatVideoStreamUrl(rawUrl) {
  return /wxapp\.tc\.qq\.com\/.*\/20302\//i.test(String(rawUrl || ''));
}

function makeSidecarSandbox(ctx, label = 'fi15') {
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
  const stubBinPath = path.join(base, 'stub-inchwise.mjs');
  const stubLogPath = path.join(base, 'stub-invocations.ndjson');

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
    INCHWISE_BIN: stubBinPath,
    SIDECAR_CONFIG: configPath,
    SIDECAR_DB: dbPath,
    SIDECAR_DATA_DIR: base,
  });

  return {
    base,
    home,
    support,
    appdata,
    localAppData,
    tmp,
    workspace,
    thumbs,
    configPath,
    dbPath,
    stubBinPath,
    stubLogPath,
    env,
  };
}

function writeStubInchwiseBin(sb, { accounts = [], accountWorks = [], widgetSummary = null } = {}) {
  const script = `#!/usr/bin/env node
import fs from 'node:fs';
const args = process.argv.slice(2);
fs.appendFileSync(${JSON.stringify(sb.stubLogPath)}, JSON.stringify(args) + '\\n', 'utf8');
if (args[0] === '--export' && args[1] === 'accounts') {
  process.stdout.write(JSON.stringify({ accounts: ${JSON.stringify(accounts)} }));
  process.exit(0);
}
if (args[0] === '--export' && args[1] === 'account-works') {
  process.stdout.write(JSON.stringify({ accounts: ${JSON.stringify(accountWorks)} }));
  process.exit(0);
}
if (args[0] === '--export' && args[1] === 'widget-summary') {
  process.stdout.write(JSON.stringify(${JSON.stringify(widgetSummary || { schemaVersion: 'cutloom-widget.v1', totalFollowers: 0, brands: [], latestEpisode: null })}));
  process.exit(0);
}
if (args[0] === 'account' && args[1] === 'snapshot' && args[2] === 'add') {
  process.stdout.write(JSON.stringify({ status: 'active', unchanged: false }));
  process.exit(0);
}
process.exit(0);
`;
  fs.writeFileSync(sb.stubBinPath, script, { encoding: 'utf8', mode: 0o700 });
  fs.chmodSync(sb.stubBinPath, 0o700);
}

const TINY_PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  'base64',
);

export const cases = [
  {
    id: 'FI-15-T1-01',
    feature: 'FI-15',
    tier: 1,
    title: 'Sidecar CLI (doctor, login, collect, comments, widget-preview) in isolated SIDECAR_CONFIG/DB/ROOT sandbox',
    tags: ['fi-15', 'sidecar', 'cli', 'isolation'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-cli');
      const hubPath = path.join(SIDECAR_SRC, 'hub.mjs');
      const token = 'mock-readonly-widget-token-24plus-chars';

      fs.writeFileSync(
        sb.configPath,
        JSON.stringify({
          driver: 'direct',
          inchwiseBin: sb.stubBinPath,
          inchwiseRoot: sb.workspace,
          chromeBin: path.join(sb.base, 'no-such-chrome'),
          defaultBrand: '测试品牌',
          profiles: {
            '测试品牌': {
              key: 'testbrand',
              chromePort: 9455,
              userDataDir: path.join(sb.support, 'Inchwise', 'sidecar', 'profiles', 'testbrand'),
              xHandle: '',
            },
          },
          web: { host: '127.0.0.1', port: 0, widgetToken: token, name: '积微' },
        }, null, 2),
        { encoding: 'utf8', mode: 0o600 },
      );

      // 1. doctor with missing INCHWISE_BIN -> exits 0, reports missing accounts without Chrome
      const missingBinEnv = { ...sb.env, INCHWISE_BIN: path.join(sb.base, 'nonexistent-bin') };
      const docRes = await ctx.sandbox.runCmd(process.execPath, [hubPath, 'doctor', '--brand', '测试品牌'], {
        cwd: sb.workspace,
        env: missingBinEnv,
        timeoutMs: 15000,
      });
      assert.equal(docRes.status, 0, `doctor stderr: ${docRes.stderr}`);
      assert.ok(docRes.stdout.includes('没读到积微的账号列表'), `unexpected doctor stdout: ${docRes.stdout}`);

      // 2. Stub bin returning empty accounts -> login, collect, comments all exit 0 cleanly without launching Chrome
      writeStubInchwiseBin(sb, {
        accounts: [],
        widgetSummary: {
          schemaVersion: 'cutloom-widget.v1',
          totalFollowers: 32100,
          brands: [{ brand: '测试品牌', followers: 32100 }],
          latestEpisode: { title: '测试节目标题', coverPath: '/tmp/secret/cover.png' },
        },
      });

      for (const cmd of ['login', 'collect', 'comments']) {
        const res = await ctx.sandbox.runCmd(process.execPath, [hubPath, cmd, '--brand', '测试品牌'], {
          cwd: sb.workspace,
          env: sb.env,
          timeoutMs: 15000,
        });
        assert.equal(res.status, 0, `hub ${cmd} failed: ${res.stderr}`);
        if (cmd === 'login') assert.ok(res.stdout.includes('没有打开登录页'));
        if (cmd === 'collect') assert.equal(JSON.parse(res.stdout)['测试品牌'].noAccounts, true);
        if (cmd === 'comments') assert.equal(JSON.parse(res.stdout)['测试品牌'].noAccounts, true);
      }

      // 3. widget-preview outputs activeOnly JSON
      const prevRes = await ctx.sandbox.runCmd(process.execPath, [hubPath, 'widget-preview'], {
        cwd: sb.workspace,
        env: sb.env,
        timeoutMs: 15000,
      });
      assert.equal(prevRes.status, 0, `widget-preview failed: ${prevRes.stderr}`);
      const preview = JSON.parse(prevRes.stdout);
      assert.equal(preview.activeOnly, true);
      assert.equal(preview.totalFollowers, 32100);

      // Verify stub received --root <sb.workspace>
      const invocations = fs.readFileSync(sb.stubLogPath, 'utf8').trim().split('\n').map((l) => JSON.parse(l));
      assert.ok(invocations.length >= 4);
      assert.ok(invocations.every((args) => args.includes('--root') && args.includes(sb.workspace)));

      return `all 5 hub CLI commands verified in isolated sandbox (${invocations.length} stub calls)`;
    },
  },
  {
    id: 'FI-15-T1-02',
    feature: 'FI-15',
    tier: 1,
    title: 'Widget HTTP Gateway: GET/HEAD 200, x-inchwise-readonly, coverPath stripped, /widget HTML & /api/widget/img',
    tags: ['fi-15', 'sidecar', 'widget', 'http'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-widget');
      const { startWidgetServer, timingSafeTokenEqual } = await importSidecar('widget-server.mjs');
      const token = 'widget-readonly-token-abcdefghij123456';
      const coverFile = path.join(sb.workspace, 'cover.png');
      fs.writeFileSync(coverFile, TINY_PNG);

      // timingSafeTokenEqual contract
      assert.equal(timingSafeTokenEqual(token, token), true);
      assert.equal(timingSafeTokenEqual(token, `${token}x`), false);
      assert.equal(timingSafeTokenEqual('', token), false);

      const srv = await startWidgetServer({
        config: {
          web: { host: '127.0.0.1', port: 0, widgetToken: token, name: '积微', owner: '测试品牌' },
        },
        host: '127.0.0.1',
        port: 0,
        thumbCacheDir: sb.thumbs,
        getSummary: () => ({
          schemaVersion: 'cutloom-widget.v1',
          generatedAt: '2026-11-26T00:00:00Z',
          activeOnly: true,
          name: '积微',
          owner: '测试品牌',
          totalFollowers: 45600,
          brands: [{ brand: '测试品牌', followers: 45600 }],
          latestEpisode: { title: '测试节目', coverPath: coverFile },
          siteConversion: null,
        }),
      });

      try {
        const port = srv.server.address().port;
        const base = `http://127.0.0.1:${port}`;

        const apiRes = await fetch(`${base}/api/widget?t=${encodeURIComponent(token)}`);
        ctx.assert.httpStatus(apiRes, 200, 'GET /api/widget');
        assert.equal(apiRes.headers.get('x-inchwise-readonly'), '1');
        const body = await apiRes.json();
        assert.equal(body.activeOnly, true);
        assert.equal(body.latestEpisode.hasCover, true);
        assert.equal(body.latestEpisode.coverPath, undefined, 'coverPath must be stripped');

        const headRes = await fetch(`${base}/api/widget`, {
          method: 'HEAD',
          headers: { 'x-widget-token': token },
        });
        ctx.assert.httpStatus(headRes, 200, 'HEAD /api/widget');

        const htmlRes = await fetch(`${base}/widget?t=${encodeURIComponent(token)}`);
        ctx.assert.httpStatus(htmlRes, 200, 'GET /widget');
        const html = await htmlRes.text();
        assert.ok(html.includes(token) && html.includes('积微'));

        const imgRes = await fetch(`${base}/api/widget/img?w=240&t=${encodeURIComponent(token)}`);
        ctx.assert.httpStatus(imgRes, 200, 'GET /api/widget/img');
        assert.match(imgRes.headers.get('content-type') || '', /^image\/(jpeg|png)/);
        const imgBuf = Buffer.from(await imgRes.arrayBuffer());
        assert.ok(imgBuf.byteLength > 8);
      } finally {
        srv.server.closeAllConnections?.();
        await new Promise((resolve) => srv.server.close(resolve));
      }

      return 'widget GET/HEAD 200, readonly header, coverPath scrub & image served';
    },
  },
  {
    id: 'FI-15-T1-03',
    feature: 'FI-15',
    tier: 1,
    title: 'Multi-brand ensureBrandProfile, 9335+ port allocation skipping 9333/9334/occupied & 0o600 persistence',
    tags: ['fi-15', 'sidecar', 'config', 'ports'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-profiles');
      const { ensureBrandProfile, allocateFreePort } = await importSidecar('config.mjs');

      // Occupy 9335+ temporarily so allocateFreePort must skip 9333, 9334, and occupiedPort
      const blocker = net.createServer();
      await new Promise((resolve) => blocker.listen(0, '127.0.0.1', resolve));
      const occupiedPort = blocker.address().port;
      try {
        const picked = await allocateFreePort(new Set([9333, 9334]), occupiedPort);
        assert.ok(picked > occupiedPort && picked !== 9333 && picked !== 9334);
      } finally {
        await new Promise((resolve) => blocker.close(resolve));
      }

      // Provision ASCII & CJK brands in isolated configPath + supportRoot
      const r1 = await ensureBrandProfile('BrandAlpha', { configPath: sb.configPath, supportRoot: sb.support });
      assert.equal(r1.created, true);
      assert.match(r1.profile.key, /^[a-z0-9-]{1,40}$/);
      assert.ok(r1.profile.chromePort >= 9335);
      assert.ok(r1.profile.userDataDir.startsWith(sb.support) || r1.profile.userDataDir.includes('Inchwise'));

      // Idempotent second call
      const r1Again = await ensureBrandProfile('BrandAlpha', { configPath: sb.configPath, supportRoot: sb.support });
      assert.equal(r1Again.created, false);
      assert.equal(r1Again.profile.chromePort, r1.profile.chromePort);

      // Second distinct CJK brand gets distinct key & port
      const r2 = await ensureBrandProfile('测试品牌二号', { configPath: sb.configPath, supportRoot: sb.support });
      assert.equal(r2.created, true);
      assert.notEqual(r2.profile.key, r1.profile.key);
      assert.notEqual(r2.profile.chromePort, r1.profile.chromePort);

      if (process.platform !== 'win32') {
        const mode = fs.statSync(sb.configPath).mode & 0o777;
        assert.equal(mode, 0o600, `Config file mode must be 0o600, got 0o${mode.toString(8)}`);
      }

      return `provisioned ${r1.profile.key}:${r1.profile.chromePort} & ${r2.profile.key}:${r2.profile.chromePort}`;
    },
  },
  {
    id: 'FI-15-T1-04',
    feature: 'FI-15',
    tier: 1,
    title: 'All 8 Sidecar follower collectors (incl. TikTok & 视频号) + ctx.mocks 6 platforms, Shorts, cover_url_token & 403 Referer retry',
    tags: ['fi-15', 'sidecar', 'platforms', 'tiktok', 'channels'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-platforms');
      const { ALL_PLATFORMS } = await importSidecar('config.mjs');
      const { scrapeFollowersForProfile } = await importSidecar('followers.mjs');

      assert.deepEqual(ALL_PLATFORMS, ['bilibili', 'xhs', 'douyin', 'channels', 'youtube', 'x', 'instagram', 'tiktok']);

      // Mock driver covering all 8 platforms including channels shadow DOM & tiktok rehydration fallback
      const mockDrv = {
        sleep: async () => {},
        async withTab(url, fn) {
          return fn({ url });
        },
        async evaluate(tab, expr) {
          if (tab.url.includes('bilibili.com')) return { total: 12000, inc: 50, tend: [{ date_key: 1763942400, total_inc: 30 }] };
          if (tab.url.includes('douyin.com')) {
            if (expr.includes('/web/api/media/user/info/')) return 24000;
            return { days: [{ day: '2026-11-24', total: 23900 }] };
          }
          if (tab.url.includes('xiaohongshu.com')) return { total: 8500, list: [{ date: '2026-11-24', total: 8400 }] };
          if (tab.url.includes('channels.weixin.qq.com')) return '关注者总数 | 15,600 | 2026/11/24 | 20 | 30 | 10 | 15,580';
          if (tab.url.includes('studio.youtube.com')) {
            if (expr.includes('document.body.innerText')) return 'Current subscribers\n34.5K';
            return { days: [{ day: '2026-11-24', net: 100 }] };
          }
          if (tab.url.includes('x.com')) return '5,400';
          if (tab.url.includes('instagram.com')) {
            if (expr.includes('profile picture')) return '/mock_ig/';
            return '9,200 followers';
          }
          if (tab.url.includes('tiktok.com')) {
            if (expr.includes('__UNIVERSAL_DATA_FOR_REHYDRATION__')) return { exact: 41200 };
            if (expr.includes('location.href=')) return 1;
            if (expr.includes('nav-profile')) return { loggedOut: false, domCount: '', bodyText: '', profileHref: '/@mocktt' };
            return '/@mocktt';
          }
          return null;
        },
      };

      const scraped = await scrapeFollowersForProfile(mockDrv, { key: 'testbrand', xHandle: 'mockx' });
      for (const slug of ALL_PLATFORMS) {
        assert.ok(scraped[slug] && typeof scraped[slug].total === 'number', `Platform ${slug} missing total`);
      }
      assert.equal(scraped.channels.total, 15600);
      assert.equal(scraped.tiktok.total, 41200);

      // Verify ctx.mocks: ALL 6 TikHub platforms + Monid async /v1/run + Shorts + 视频号 cover_url_token + YouTube RSS + Media 403 Referer retry
      const { baseUrls, env } = ctx.mocks;
      const thHeaders = { Authorization: `Bearer ${env.TIKHUB_API_KEY}` };
      const thPostHeaders = { ...thHeaders, 'Content-Type': 'application/json' };

      // 1) Bilibili
      const biliProfRes = await fetch(`${baseUrls.tikhub}/api/v1/bilibili/web/fetch_user_profile?host_mid=10000001`, { headers: thHeaders });
      ctx.assert.httpStatus(biliProfRes, 200, 'tikhub bilibili profile');
      assert.equal((await biliProfRes.json()).data.name, '测试创作者B站');
      const biliVideosRes = await fetch(`${baseUrls.tikhub}/api/v1/bilibili/web/fetch_user_post_videos?host_mid=10000001&pn=1`, { headers: thHeaders });
      ctx.assert.httpStatus(biliVideosRes, 200, 'tikhub bilibili videos');
      const biliVlist = (await biliVideosRes.json()).data.list.vlist;
      assert.equal(biliVlist[0].bvid, 'BV1mock000001');
      assert.ok(biliVlist[0].pic.startsWith('https://'));

      // 2) Xiaohongshu
      const xhsProfRes = await fetch(`${baseUrls.tikhub}/api/v1/xiaohongshu/app_v2/get_user_info?user_id=640000000000000001000001`, { headers: thHeaders });
      ctx.assert.httpStatus(xhsProfRes, 200, 'tikhub xhs profile');
      assert.equal((await xhsProfRes.json()).data.fans, 6800);
      const xhsNotesRes = await fetch(`${baseUrls.tikhub}/api/v1/xiaohongshu/app_v2/get_user_posted_notes?user_id=640000000000000001000001`, { headers: thHeaders });
      ctx.assert.httpStatus(xhsNotesRes, 200, 'tikhub xhs notes');
      const xhsNotes = (await xhsNotesRes.json()).data.notes;
      assert.equal(xhsNotes[0].note_id, '670000000000000001000001');
      assert.ok(xhsNotes[0].cover.url.startsWith('https://'));

      // 3) Douyin
      const dyProfRes = await fetch(`${baseUrls.tikhub}/api/v1/douyin/web/handler_user_profile?sec_user_id=MS4wLjABAAAAmockDouyinSecUid0001`, { headers: thHeaders });
      ctx.assert.httpStatus(dyProfRes, 200, 'tikhub douyin profile');
      assert.equal((await dyProfRes.json()).data.user.follower_count, 45200);
      const dyVideosRes = await fetch(`${baseUrls.tikhub}/api/v1/douyin/web/fetch_user_post_videos?sec_user_id=MS4wLjABAAAAmockDouyinSecUid0001`, { headers: thHeaders });
      ctx.assert.httpStatus(dyVideosRes, 200, 'tikhub douyin videos');
      const dyAweme = (await dyVideosRes.json()).data.aweme_list[0];
      assert.equal(dyAweme.aweme_id, '7440000000000000001');
      assert.ok(dyAweme.video.cover.url_list[0].startsWith('https://'));

      // 4) WeChat Channels (cover_url_token + anti-video-stream 20302 guard + thumb_url_token + Monid async /v1/run)
      const wxProfRes = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_profile`, {
        method: 'POST',
        headers: thPostHeaders,
        body: JSON.stringify({ username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder' }),
      });
      ctx.assert.httpStatus(wxProfRes, 200, 'tikhub wechat profile');
      assert.equal((await wxProfRes.json()).data.contact.fans_count, 21300);

      const wxPage1Res = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: thPostHeaders,
        body: JSON.stringify({ username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder' }),
      });
      ctx.assert.httpStatus(wxPage1Res, 200, 'tikhub wechat page1');
      const wxMedia1 = (await wxPage1Res.json()).data.object[0].objectDesc.media[0];
      const wxCover1 = appendWeChatToken(wxMedia1.cover_url, wxMedia1.cover_url_token);
      assert.ok(wxCover1.endsWith('&token=mockTokenABC123'), `Unexpected WeChat cover_url_token assembly: ${wxCover1}`);
      assert.equal(isWeChatVideoStreamUrl(wxCover1), false);

      const wxPage2Res = await fetch(`${baseUrls.tikhub}/api/v1/wechat_channels/v2/fetch_user_videos`, {
        method: 'POST',
        headers: thPostHeaders,
        body: JSON.stringify({ username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder', last_buffer: 'mock_wx_buffer_2' }),
      });
      ctx.assert.httpStatus(wxPage2Res, 200, 'tikhub wechat page2');
      const wxMedia2 = (await wxPage2Res.json()).data.object[0].objectDesc.media[0];
      assert.equal(isWeChatVideoStreamUrl(wxMedia2.cover_url), true, 'wxapp.tc.qq.com/.../20302/ stream URL must be rejected as cover');
      const wxThumb2 = appendWeChatToken(wxMedia2.thumb_url, wxMedia2.thumb_url_token);
      assert.equal(wxThumb2, 'https://finder.video.qq.com/251/20304/stodownload?m=mockthumb2&token=mockTokenXYZ789');

      // Monid async /v1/run + /v1/runs/{runId}
      const monidHeaders = { Authorization: `Bearer ${env.MONID_API_KEY}`, 'Content-Type': 'application/json' };
      const monidRunRes = await fetch(`${baseUrls.monid}/v1/run`, {
        method: 'POST',
        headers: monidHeaders,
        body: JSON.stringify({
          endpoint: '/api/v1/wechat_channels/v2/fetch_user_videos',
          input: { body: { username: 'v2_060000231003b20faec8c0ec8c1dc6d4cc053230b077@finder' } },
        }),
      });
      ctx.assert.httpStatus(monidRunRes, 202, 'monid async /v1/run');
      const monidRunStart = await monidRunRes.json();
      assert.equal(monidRunStart.status, 'RUNNING');
      const monidPollRes = await fetch(`${baseUrls.monid}/v1/runs/${monidRunStart.runId}`, { headers: monidHeaders });
      ctx.assert.httpStatus(monidPollRes, 200, 'monid /v1/runs/{id}');
      const monidTerminal = await monidPollRes.json();
      assert.equal(monidTerminal.status, 'COMPLETED');
      assert.equal(monidTerminal.providerResponse?.httpStatus, 200);
      assert.equal(monidTerminal.output.object[0].objectDesc.media[0].cover_url_token, 'mockTokenABC123');

      // 5) YouTube + Shorts + Atom RSS
      const shortsRes = await fetch(`${baseUrls.tikhub}/api/v1/youtube/web/get_channel_short_videos?channel_id=UCmockChannel0000000001`, { headers: thHeaders });
      ctx.assert.httpStatus(shortsRes, 200, 'tikhub youtube shorts');
      const shortsBody = await shortsRes.json();
      assert.equal(shortsBody.data.videos[0].type, 'SHORTS');
      assert.equal(shortsBody.data.videos[0].number_of_views, '48K views');

      const rssRes = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001`);
      ctx.assert.httpStatus(rssRes, 200, 'youtube rss shorts');
      assert.ok((await rssRes.text()).includes('/shorts/'));

      // 6) TikTok
      const ttProfRes = await fetch(`${baseUrls.tikhub}/api/v1/tiktok/web/fetch_user_profile?uniqueId=tiktok_mock_01`, { headers: thHeaders });
      ctx.assert.httpStatus(ttProfRes, 200, 'tikhub tiktok profile');
      assert.equal((await ttProfRes.json()).data.userInfo.stats.followerCount, 76500);
      const ttVideosRes = await fetch(`${baseUrls.tikhub}/api/v1/tiktok/app/v3/fetch_user_post_videos?sec_uid=MS4wLjABAAAAmockTikTokSecUid0001`, { headers: thHeaders });
      ctx.assert.httpStatus(ttVideosRes, 200, 'tikhub tiktok videos');
      const ttCover = (await ttVideosRes.json()).data.aweme_list[0].video.cover_original_scale.url_list[0];
      assert.ok(ttCover.includes('tiktokcdn-eu.com'));

      // 7) Media 403 Referer retry (TikTok + WeChat)
      const cover403 = await fetch(`${baseUrls.media}/image/tt-cover.png?requireReferer=tiktok`);
      ctx.assert.httpStatus(cover403, 403, 'tiktok CDN without Referer');
      const cover200 = await fetch(`${baseUrls.media}/image/tt-cover.png?requireReferer=tiktok`, {
        headers: { Referer: 'https://www.tiktok.com/' },
      });
      ctx.assert.httpStatus(cover200, 200, 'tiktok CDN Referer retry');

      const wxImg403 = await fetch(`${baseUrls.media}/image/wx-cover.png?requireReferer=wechat`);
      ctx.assert.httpStatus(wxImg403, 403, 'wechat CDN without Referer');
      const wxImg200 = await fetch(`${baseUrls.media}/image/wx-cover.png?requireReferer=wechat`, {
        headers: { Referer: 'https://channels.weixin.qq.com/' },
      });
      ctx.assert.httpStatus(wxImg200, 200, 'wechat CDN Referer retry');

      // In --mode app, verify sidecar test suite passes in isolated TMPDIR & INCHWISE_BIN with override vars unset
      if (ctx.mode === 'app') {
        const res = await ctx.sandbox.runCmd(process.execPath, ['--test', 'test/*.test.mjs'], {
          cwd: path.join(REPO_ROOT, 'sidecar'),
          env: ctx.sandbox.sanitizedChildEnv({
            HOME: sb.home,
            USERPROFILE: sb.home,
            APPDATA: sb.appdata,
            LOCALAPPDATA: sb.localAppData,
            TMPDIR: sb.tmp,
            TEMP: sb.tmp,
            TMP: sb.tmp,
            INCHWISE_ROOT: undefined,
            INCHWISE_SUPPORT: undefined,
            SIDECAR_CONFIG: undefined,
            SIDECAR_DB: undefined,
            SIDECAR_DATA_DIR: undefined,
            INCHWISE_BIN: path.join(sb.base, 'nonexistent-static-mode'),
          }),
          timeoutMs: 30000,
        });
        assert.equal(res.status, 0, `sidecar npm test failed: ${res.stdout}\n${res.stderr}`);
      }

      return `all ${ALL_PLATFORMS.length} platforms + 6 TikHub/Monid gateways + Shorts + cover_url_token + Referer retry verified`;
    },
  },
  {
    id: 'FI-15-T1-05',
    feature: 'FI-15',
    tier: 1,
    title: 'Comments inchwise-comments.v1 persistence (0o600/0o700), chrome-shim env scrub & Windows Edge/Chrome discovery contract',
    tags: ['fi-15', 'sidecar', 'comments', 'chrome-shim', 'windows-contract'],
    async run(ctx) {
      const sb = makeSidecarSandbox(ctx, 'fi15-comments');
      const { collectComments } = await importSidecar('comments.mjs');
      const { createChromeShim } = await importSidecar('chrome-shim.mjs');
      const { openSidecarDB } = await importSidecar('db.mjs');

      const db = openSidecarDB(sb.dbPath);
      const mockDrv = {
        async ensure() {},
        async withTab(_url, fn) { return fn({ id: 1 }); },
        async evaluate() {},
        async close() {},
      };
      const fakeReaders = {
        async bilibili(_drv, works, _limits, onRead) {
          const got = {
            total: 1,
            comments: [{ id: 'c1', text: 'O&#39;Eat 测试评论', timeText: '3天前', likes: 5 }],
          };
          for (const w of works) await onRead(w, got);
          return { [works[0].id]: got };
        },
      };

      const cfg = {
        inchwiseRoot: sb.workspace,
        chromeBin: path.join(sb.base, 'fake-chrome'),
        defaultBrand: '测试品牌',
        profiles: {
          '测试品牌': { key: 'testbrand', brand: '测试品牌', chromePort: 9466, userDataDir: path.join(sb.support, 'profiles', 'testbrand') },
        },
      };

      try {
        const res = await collectComments({
          config: cfg,
          db,
          brand: '测试品牌',
          work: 'B站:BV1c001',
          rootOverride: sb.workspace,
          drvFactory: () => mockDrv,
          readers: fakeReaders,
          accounts: [{ id: 'acc_1', brand: '测试品牌', platform: 'B站', enabled: true }],
          works: [{ accountId: 'acc_1', works: [{ id: 'BV1c001', title: '测试作品', comments: 1 }] }],
        });
        assert.equal(res.platforms.bilibili.files, 1);

        const writtenFile = path.join(sb.workspace, 'comments', 'acc_1', 'BV1c001.json');
        assert.equal(fs.existsSync(writtenFile), true);
        const parsed = JSON.parse(fs.readFileSync(writtenFile, 'utf8'));
        assert.equal(parsed.schemaVersion, 'inchwise-comments.v1');
        assert.equal(parsed.comments[0].text, "O'Eat 测试评论");
        assert.equal(parsed.comments[0].timeApproximate, true);
        if (process.platform !== 'win32') {
          assert.equal(fs.statSync(writtenFile).mode & 0o777, 0o600);
          assert.equal(fs.statSync(path.dirname(writtenFile)).mode & 0o777, 0o700);
        }
      } finally {
        db.close();
      }

      // chrome-shim launchChrome env scrubbing & --remote-debugging-address=127.0.0.1
      let spawnedSpec = null;
      let readyChecks = 0;
      const prevWebhook = process.env.FEISHU_WEBHOOK;
      process.env.FEISHU_WEBHOOK = 'https://hooks.example.invalid/secret';
      try {
        const profileDir = path.join(sb.support, 'profiles', 'testbrand');
        const shim = createChromeShim(
          { brand: '测试品牌', key: 'testbrand', chromePort: 9467, userDataDir: profileDir, chromeBin: '/fake/chrome' },
          {
            spawn: (bin, args, opts) => {
              spawnedSpec = { bin, args, opts };
              return { pid: 0, unref() {} };
            },
            fetch: async () => {
              readyChecks += 1;
              if (readyChecks === 1) throw new Error('not started yet');
              return { ok: true, json: async () => ({ webSocketDebuggerUrl: 'ws://127.0.0.1:9467/devtools/browser/mock' }) };
            },
            processCommand: () => `/fake/chrome --user-data-dir=${profileDir} --remote-debugging-port=9467`,
          },
        );
        await shim.launchChrome();
        assert.ok(spawnedSpec.args.includes('--remote-debugging-address=127.0.0.1'));
        assert.ok(spawnedSpec.args.includes(`--user-data-dir=${profileDir}`));
        assert.equal(spawnedSpec.opts.env.FEISHU_WEBHOOK, undefined, 'FEISHU_WEBHOOK must be scrubbed from Chrome child env');

        // Behavioral Windows Microsoft Edge assertOwnProfile test via deps.processCommand
        const edgeBin = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
        const winProfileDir = path.join(sb.appdata, 'Inchwise', 'sidecar', 'profiles', 'win-edge-brand');
        const edgeShim = createChromeShim(
          { brand: 'EdgeBrand', key: 'win-edge-brand', chromePort: 9468, userDataDir: winProfileDir, chromeBin: edgeBin },
          {
            fetch: async () => ({ ok: true, json: async () => ({ webSocketDebuggerUrl: 'ws://127.0.0.1:9468/devtools/browser/edge' }) }),
            processCommand: () => `"${edgeBin}" --user-data-dir=${winProfileDir} --remote-debugging-port=9468`,
          },
        );
        await edgeShim.launchChrome();

        const badEdgeShim = createChromeShim(
          { brand: 'EdgeBrand', key: 'win-edge-brand', chromePort: 9468, userDataDir: winProfileDir, chromeBin: edgeBin },
          {
            fetch: async () => ({ ok: true, json: async () => ({ webSocketDebuggerUrl: 'ws://127.0.0.1:9468/devtools/browser/edge' }) }),
            processCommand: () => `"${edgeBin}" --user-data-dir=${winProfileDir}-old --remote-debugging-port=9468`,
          },
        );
        await ctx.assert.throwsAsync(() => badEdgeShim.launchChrome(), /不是「EdgeBrand」/);
      } finally {
        if (prevWebhook === undefined) delete process.env.FEISHU_WEBHOOK;
        else process.env.FEISHU_WEBHOOK = prevWebhook;
      }

      // In --mode app, enforce comment-stripped Windows Chrome/Edge discovery & win32 inspection in sidecar/src/
      if (ctx.mode === 'app') {
        const configCode = stripJsComments(fs.readFileSync(path.join(SIDECAR_SRC, 'config.mjs'), 'utf8'));
        const shimCode = stripJsComments(fs.readFileSync(path.join(SIDECAR_SRC, 'chrome-shim.mjs'), 'utf8'));
        assert.ok(
          /\bwin32\b/.test(configCode) && /\bAPPDATA\b/.test(configCode) && /msedge|Microsoft[\\/]+Edge/i.test(configCode),
          'sidecar/src/config.mjs must implement win32 APPDATA and Windows Chrome/Edge discovery (non-comment code)',
        );
        assert.ok(
          /\bwin32\b/.test(shimCode) && /(?:Get-CimInstance|Get-NetTCPConnection|netstat|powershell|wmic|taskkill)/i.test(shimCode),
          'sidecar/src/chrome-shim.mjs must implement win32 port/process inspection (non-comment code)',
        );
      }

      return 'inchwise-comments.v1 0o600/0o700 + chrome-shim env scrub + Windows Edge profile guard verified';
    },
  },
];
