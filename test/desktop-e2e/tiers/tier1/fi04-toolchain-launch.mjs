import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createSandbox, sanitizedChildEnv } from '../../lib/sandbox.mjs';
import { checkLayoutGeometry, SKETCHBOOK_TOKENS, verifyThemeTokens } from '../../lib/visual.mjs';

function buildSketchbookSampleHtml(theme) {
  const t = SKETCHBOOK_TOKENS[theme];
  return `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <style>
    body {
      margin: 0;
      padding: 24px;
      background: ${t.paper};
      color: ${t.ink};
      font-family: -apple-system, BlinkMacSystemFont, sans-serif;
    }
    .sketch-card {
      background: ${t.cardPaper};
      border: 1px solid ${t.ink};
      border-radius: 10px;
      padding: 16px;
      max-width: 480px;
    }
    .stat-value {
      font-variant-numeric: tabular-nums;
      font-size: 28px;
      font-weight: 600;
    }
    .muted { color: ${t.inkMuted}; }
    .btn-primary {
      min-height: 32px;
      min-width: 96px;
      padding: 6px 14px;
      background: ${t.brandBlue};
      color: #111111;
      border: 1px solid ${t.ink};
      border-radius: 6px;
      font-weight: 600;
    }
  </style>
</head>
<body>
  <main>
    <section class="sketch-card" data-card>
      <h1>Inchwise Sketchbook Harness (${theme})</h1>
      <div class="stat-value" data-stat>124,580</div>
      <p class="muted">Cross-platform opaque-box check</p>
      <button class="btn-primary" data-primary="true">Refresh</button>
    </section>
  </main>
</body>
</html>`;
}

export const cases = [
  {
    id: 'FI-04-T1-01',
    feature: 'FI-04',
    tier: 1,
    title: 'Sandbox --root creation, sensitive env scrubbing, and clean teardown',
    tags: ['sandbox', 'isolation'],
    async run(ctx) {
      const sb = createSandbox({ prefix: 'inchwise-fi04-t1-' });
      const createdDir = sb.sandboxDir;
      try {
        for (const sub of [sb.root, sb.home, sb.tmp, sb.logs]) {
          assert.equal(fs.existsSync(sub), true, `Expected subdir ${sub}`);
        }
        const prevMonid = process.env.MONID_API_KEY;
        const prevTikhub = process.env.TIKHUB_API_KEY;
        process.env.MONID_API_KEY = 'should-be-stripped';
        process.env.TIKHUB_API_KEY = 'should-be-stripped';
        try {
          const scrubbed = sanitizedChildEnv({ CUSTOM_SAFE_FLAG: '1' });
          assert.equal(scrubbed.MONID_API_KEY, undefined);
          assert.equal(scrubbed.TIKHUB_API_KEY, undefined);
          assert.equal(scrubbed.CUSTOM_SAFE_FLAG, '1');
        } finally {
          if (prevMonid === undefined) delete process.env.MONID_API_KEY;
          else process.env.MONID_API_KEY = prevMonid;
          if (prevTikhub === undefined) delete process.env.TIKHUB_API_KEY;
          else process.env.TIKHUB_API_KEY = prevTikhub;
        }
      } finally {
        sb.cleanup();
      }
      assert.equal(fs.existsSync(createdDir), false, 'Sandbox directory must be removed on cleanup');
      assert.ok(ctx.sandboxRoot, 'Runner ctx.sandboxRoot active');
      return 'sandbox isolation + env scrub + cleanup verified';
    },
  },
  {
    id: 'FI-04-T1-02',
    feature: 'FI-04',
    tier: 1,
    title: 'Playwright headless Chromium launch & Sketchbook Light/Dark visual check',
    tags: ['playwright', 'visual', 'light-dark'],
    async run(ctx) {
      const chromiumPath = ctx.appDriver.resolveChromiumExecutablePath();
      assert.equal(fs.existsSync(chromiumPath), true, `Chromium executable missing: ${chromiumPath}`);

      verifyThemeTokens(SKETCHBOOK_TOKENS.light, 'light');
      verifyThemeTokens(SKETCHBOOK_TOKENS.dark, 'dark');

      const lightGeom = await ctx.appDriver.withPage(
        { html: buildSketchbookSampleHtml('light'), colorScheme: 'light' },
        async (page) => checkLayoutGeometry(page, { theme: 'light' }),
      );
      const darkGeom = await ctx.appDriver.withPage(
        { html: buildSketchbookSampleHtml('dark'), colorScheme: 'dark' },
        async (page) => checkLayoutGeometry(page, { theme: 'dark' }),
      );

      assert.ok(lightGeom.bgLum >= 0.85);
      assert.ok(darkGeom.bgLum <= 0.12);
      return `chromium=${path.basename(chromiumPath)} lightLum=${lightGeom.bgLum.toFixed(2)} darkLum=${darkGeom.bgLum.toFixed(2)}`;
    },
  },
  {
    id: 'FI-04-T1-03',
    feature: 'FI-04',
    tier: 1,
    title: 'Mock cluster startup, env contract export, and all 5 mock endpoints live check',
    tags: ['mocks', 'cluster'],
    async run(ctx) {
      const { baseUrls, env } = ctx.mocks;
      assert.equal(env.INCHWISE_MOCK_CLUSTER, '1');
      assert.equal(env.MONID_API_BASE, baseUrls.monid);
      assert.equal(env.TIKHUB_API_BASE, baseUrls.tikhub);
      assert.equal(env.YOUTUBE_RSS_BASE, baseUrls.youtubeRss);
      assert.equal(env.DEEPSEEK_API_BASE, baseUrls.deepseek);
      assert.equal(env.MEDIA_MOCK_BASE, baseUrls.media);

      const monidRes = await fetch(`${baseUrls.monid}/v1/wallet/balance`, {
        headers: { Authorization: `Bearer ${env.MONID_API_KEY}` },
      });
      ctx.assert.httpStatus(monidRes, 200, 'monid wallet');
      const wallet = await monidRes.json();
      assert.equal(typeof wallet.balanceUsd, 'number');

      const tikhubRes = await fetch(`${baseUrls.tikhub}/api/v1/tikhub/user/get_user_info`, {
        headers: { Authorization: `Bearer ${env.TIKHUB_API_KEY}` },
      });
      ctx.assert.httpStatus(tikhubRes, 200, 'tikhub user_info');

      const rssRes = await fetch(`${baseUrls.youtubeRss}/feeds/videos.xml?channel_id=UCmockChannel0000000001`);
      ctx.assert.httpStatus(rssRes, 200, 'youtube rss');
      const rssXml = await rssRes.text();
      assert.ok(rssXml.includes('/shorts/'), 'YouTube RSS should include shorts entries');

      const dsRes = await fetch(`${baseUrls.deepseek}/models`, {
        headers: { Authorization: `Bearer ${env.DEEPSEEK_API_KEY}` },
      });
      ctx.assert.httpStatus(dsRes, 200, 'deepseek models');

      const mediaRes = await fetch(`${baseUrls.media}/video/sample.mp4`, {
        headers: { Range: 'bytes=0-127' },
      });
      ctx.assert.httpStatus(mediaRes, 206, 'media byte range');
      assert.equal(mediaRes.headers.get('content-range'), `bytes 0-127/${ctx.mocks.mocks.media.videoBytes}`);

      return '5 mock servers healthy on loopback dynamic ports';
    },
  },
  {
    id: 'FI-04-T1-04',
    feature: 'FI-04',
    tier: 1,
    title: 'CanonicalJSON self-test, Swift parity on fixtures, and real-state SHA-256 guard baseline',
    tags: ['canonical', 'guards', 'fixtures'],
    async run(ctx) {
      const res = ctx.canonical.selfTest();
      assert.equal(res.ok, true);
      assert.equal(res.checkedFixtures.length, 2);

      const stateV2Path = path.join(ctx.fixturesDir, 'state-v2-valid.json');
      const stateV2 = JSON.parse(fs.readFileSync(stateV2Path, 'utf8'));
      ctx.assert.stateV2Envelope(stateV2, 'state-v2-valid.json');
      ctx.assert.canonicalParity(stateV2, null, 'state-v2-valid.json');

      const swiftCmp = ctx.canonical.computeSwiftCanonicalHash(stateV2Path);
      if (swiftCmp.available) {
        assert.equal(swiftCmp.hash, stateV2.coreMeta.stateHash, 'Swift CanonicalJSON parity mismatch');
      }

      const realBefore = ctx.guards.captureRealStateSet();
      assert.ok(Object.prototype.hasOwnProperty.call(realBefore, 'inchwiseState'));
      return `canonical parity ok (swift=${swiftCmp.available ? 'verified' : 'skipped'})`;
    },
  },
  {
    id: 'FI-04-T1-05',
    feature: 'FI-04',
    tier: 1,
    title: 'Launch contract verification (--root injection, mock env wiring, and --mode app validation)',
    tags: ['launch', 'cli-contract'],
    async run(ctx) {
      const spec = ctx.appDriver.buildLaunchSpec();
      assert.deepEqual(spec.args, ['--root', ctx.sandboxRoot]);
      assert.equal(spec.env.INCHWISE_ROOT, ctx.sandboxRoot);
      assert.equal(spec.env.INCHWISE_MOCK_CLUSTER, '1');
      assert.ok(spec.env.MONID_API_BASE.startsWith('http://127.0.0.1:'));

      if (ctx.mode === 'app') {
        await ctx.appDriver.verifyBinaryLaunchContract();
        if (ctx.appDriver.uiUrl) {
          await ctx.appDriver.withPage({ url: ctx.appDriver.uiUrl }, async (page) => {
            const title = await page.title();
            assert.ok(typeof title === 'string');
          });
        }
      }
      return `launch spec verified for mode=${ctx.mode}`;
    },
  },
];
