import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  analyzeTray18x18Pixels,
  buildMenuBarTray18Svg,
  createThemeSwitchDebouncer,
  parseIcns,
  parseIco,
  parsePng,
  renderSvgInPlaywrightCanvas,
  resolveMacosBundleIconStrategy,
  resolveWindowsAppsUseLightTheme,
  validateIcoCompleteness,
  validateSquareIconPng,
} from '../../lib/domain-b-visual-ext.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../../../..');

function buildMinimalIco({ entriesSpec }) {
  // Helper to construct deterministic ICO buffers for negative/boundary tests.
  const validIco = fs.readFileSync(path.join(REPO_ROOT, 'desktop', 'src-tauri', 'icons', 'icon.ico'));
  const parsed = parseIco(validIco);
  const slices = new Map(parsed.entries.map((e) => [e.width, validIco.subarray(e.imageOffset, e.imageOffset + e.bytesInRes)]));

  const count = entriesSpec.length;
  const dirSize = 6 + count * 16;
  let totalPayload = 0;
  const payloads = entriesSpec.map((spec) => {
    const payload = spec.payload || slices.get(spec.payloadSize || spec.w) || Buffer.alloc(64);
    totalPayload += payload.length;
    return { spec, payload };
  });

  const out = Buffer.alloc(dirSize + totalPayload);
  out.writeUInt16LE(0, 0);
  out.writeUInt16LE(1, 2);
  out.writeUInt16LE(count, 4);

  let dataOffset = dirSize;
  for (let i = 0; i < count; i += 1) {
    const { spec, payload } = payloads[i];
    const base = 6 + i * 16;
    out.writeUInt8(spec.w === 256 ? 0 : spec.w, base);
    out.writeUInt8(spec.h === 256 ? 0 : spec.h, base + 1);
    out.writeUInt8(0, base + 2);
    out.writeUInt8(0, base + 3);
    out.writeUInt16LE(1, base + 4);
    out.writeUInt16LE(spec.bpp ?? 32, base + 6);
    out.writeUInt32LE(payload.length, base + 8);
    out.writeUInt32LE(dataOffset, base + 12);
    payload.copy(out, dataOffset);
    dataOffset += payload.length;
  }
  return out;
}

export const cases = [
  {
    id: 'FI-16-T2-01',
    feature: 'FI-16',
    tier: 2,
    title: 'Corrupt, 0-byte, truncated, wrong-magic, and dimension-mismatched PNG/ICNS/ICO rejection',
    tags: ['icons', 'corrupt', 'error-handling'],
    async run() {
      assert.throws(() => parsePng(Buffer.alloc(0)), /truncated/i);
      assert.throws(() => parsePng(Buffer.from('GIF89a' + '0'.repeat(40))), /Invalid PNG signature/i);

      // PNG with 0x0 dimensions in IHDR
      const realPng = Buffer.from(fs.readFileSync(path.join(REPO_ROOT, 'desktop', 'src-tauri', 'icons', '32x32.png')));
      const zeroDimPng = Buffer.from(realPng);
      zeroDimPng.writeUInt32BE(0, 16);
      assert.throws(() => parsePng(zeroDimPng), /Invalid PNG dimensions/i);

      // PNG with 0-byte IDAT chunk
      const emptyIdatPng = Buffer.concat([
        realPng.subarray(0, 33),
        Buffer.from([0, 0, 0, 0, 0x49, 0x44, 0x41, 0x54, 0x35, 0xaf, 0x06, 0x1e]),
        Buffer.from([0, 0, 0, 0, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82]),
      ]);
      assert.throws(() => parsePng(emptyIdatPng), /IDAT chunk with 0-byte payload/i);

      assert.throws(() => parseIcns(Buffer.alloc(0)), /truncated/i);
      assert.throws(() => parseIcns(Buffer.from('<html>not-icns</html>')), /Invalid ICNS magic/i);
      const realIcns = fs.readFileSync(path.join(REPO_ROOT, 'macos', 'Assets', 'AppIcon.icns'));
      assert.throws(() => parseIcns(realIcns.subarray(0, 128)), /totalLength/i);

      assert.throws(() => parseIco(Buffer.alloc(0)), /truncated/i);
      // ICO directory count=99 pointing past EOF
      const oobIco = Buffer.alloc(32);
      oobIco.writeUInt16LE(0, 0);
      oobIco.writeUInt16LE(1, 2);
      oobIco.writeUInt16LE(99, 4);
      assert.throws(() => parseIco(oobIco), /directory truncated/i);

      // ICO entry claiming 32x32 while embedded PNG is 16x16
      const mismatchIco = buildMinimalIco({
        entriesSpec: [{ w: 32, h: 32, payloadSize: 16 }],
      });
      assert.throws(() => parseIco(mismatchIco), /width 32 != embedded PNG width 16/i);

      return 'All corrupt/0-byte/truncated/mismatched PNG, ICNS & ICO inputs rejected loudly';
    },
  },
  {
    id: 'FI-16-T2-02',
    feature: 'FI-16',
    tier: 2,
    title: 'Windows AppsUseLightTheme missing, corrupt, negative & out-of-range fallback safely to Light (1)',
    tags: ['icons', 'windows', 'registry', 'fallback'],
    async run() {
      for (const bad of [null, undefined, '', 'invalid_sz', -1, 2, 0xFFFFFFFF, {}, NaN]) {
        const res = resolveWindowsAppsUseLightTheme(bad);
        assert.equal(res.lightTheme, true, `Expected safe Light default for ${String(bad)}`);
        assert.equal(res.registryValue, 1);
        assert.equal(res.trayVariant, 'light');
        assert.equal(res.defaulted, true);
      }
      return 'Missing/corrupt/out-of-range AppsUseLightTheme safely defaulted to Light (1)';
    },
  },
  {
    id: 'FI-16-T2-03',
    feature: 'FI-16',
    tier: 2,
    title: 'Missing actool MUST NOT inject CFBundleIconName & missing AppIcon-Dark.icns falls back safely',
    tags: ['icons', 'macos', 'anti-flicker', 'fallback'],
    async run() {
      const noActool = resolveMacosBundleIconStrategy({
        hasActool: false,
        staticIconEnv: 'dark',
        hasDarkIcns: false,
      });
      assert.equal(noActool.assetsCarCompiled, false);
      assert.equal(noActool.injectCFBundleIconName, false, 'CFBundleIconName must not be set without Assets.car');
      assert.equal(noActool.selectedIcns, 'AppIcon.icns');
      assert.ok(noActool.warning && noActool.warning.includes('missing'));

      const invalidEnv = resolveMacosBundleIconStrategy({
        hasActool: false,
        staticIconEnv: 'neon-invalid',
        appleInterfaceStyle: 'Dark',
      });
      assert.equal(invalidEnv.injectCFBundleIconName, false);
      assert.equal(invalidEnv.selectedIcns, 'AppIcon-Dark.icns');
      return 'No-actool anti-flicker guard & missing AppIcon-Dark.icns fallback verified';
    },
  },
  {
    id: 'FI-16-T2-04',
    feature: 'FI-16',
    tier: 2,
    title: 'Rapid Light<->Dark theme switch debounce (20 bursts -> 0 mid-burst, <= 1 apply after settle)',
    tags: ['icons', 'debounce', 'anti-flicker'],
    async run() {
      const debouncer = createThemeSwitchDebouncer({ debounceMs: 90 });
      for (let i = 0; i < 20; i += 1) {
        debouncer.notify(i % 2 === 0 ? 'dark' : 'light');
        await new Promise((r) => setTimeout(r, 4));
      }
      assert.equal(debouncer.getApplyCount(), 0, 'Must emit 0 applies mid-burst');
      assert.equal(debouncer.hasPending(), true);
      await new Promise((r) => setTimeout(r, 140));
      assert.equal(debouncer.getApplyCount(), 1, 'Must apply exactly once after settle');
      assert.deepEqual(debouncer.getAppliedHistory(), ['light']);
      return '20-burst rapid theme switch debounced cleanly to 1 final apply';
    },
  },
  {
    id: 'FI-16-T2-05',
    feature: 'FI-16',
    tier: 2,
    title: '18x18 tray icon clarity boundary rejects blank 0-alpha & solid blob, accepts crisp glyph',
    tags: ['icons', 'tray-icon', 'clarity', 'bva'],
    async run(ctx) {
      return ctx.appDriver.withPage({ html: '<!doctype html><html><body></body></html>' }, async (page) => {
        // Blank 0-alpha
        const blankRgba = new Array(18 * 18 * 4).fill(0);
        const blankRes = analyzeTray18x18Pixels(blankRgba, 18, 18);
        assert.equal(blankRes.isBlank, true);
        assert.equal(blankRes.isCrispGlyph, false);

        // Solid blob (all pixels opaque)
        const blobRgba = await renderSvgInPlaywrightCanvas(
          page,
          '<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18"><rect x="0" y="0" width="18" height="18" fill="#000"/></svg>',
          18,
          18,
        );
        const blobRes = analyzeTray18x18Pixels(blobRgba, 18, 18);
        assert.equal(blobRes.isSolidBlob, true);
        assert.equal(blobRes.isCrispGlyph, false);

        // Crisp phyllotaxis glyph
        const crispRgba = await renderSvgInPlaywrightCanvas(page, buildMenuBarTray18Svg('#1A1A1D'), 18, 18);
        const crispRes = analyzeTray18x18Pixels(crispRgba, 18, 18);
        assert.equal(crispRes.isBlank, false);
        assert.equal(crispRes.isSolidBlob, false);
        assert.equal(crispRes.isCrispGlyph, true);
        return `18x18 clarity gates verified (blank=${blankRes.opaqueFraction}, blob=${blobRes.opaqueFraction}, crisp=${crispRes.opaqueFraction.toFixed(2)})`;
      });
    },
  },
  {
    id: 'FI-16-T2-06',
    feature: 'FI-16',
    tier: 2,
    title: 'Duplicate ICO sizes, missing 256x256 HiDPI slot & non-square PNG rejection',
    tags: ['icons', 'ico', 'bva'],
    async run() {
      const dupIco = parseIco(buildMinimalIco({
        entriesSpec: [
          { w: 16, h: 16 },
          { w: 32, h: 32 },
          { w: 32, h: 32 },
          { w: 256, h: 256 },
        ],
      }));
      assert.throws(() => validateIcoCompleteness(dupIco, [16, 32, 256]), /Duplicate ICO size entry: 32x32/i);

      const no256Ico = parseIco(buildMinimalIco({
        entriesSpec: [
          { w: 16, h: 16 },
          { w: 24, h: 24 },
          { w: 32, h: 32 },
          { w: 48, h: 48 },
          { w: 64, h: 64 },
          { w: 128, h: 128 },
        ],
      }));
      assert.throws(() => validateIcoCompleteness(no256Ico), /Missing required ICO slot: 256x256/i);

      // Non-square PNG (64x32) MUST be rejected by square icon validator
      const nonSquare = Buffer.from(fs.readFileSync(path.join(REPO_ROOT, 'desktop', 'src-tauri', 'icons', '32x32.png')));
      nonSquare.writeUInt32BE(64, 16);
      nonSquare.writeUInt32BE(32, 20);
      assert.throws(() => parsePng(nonSquare, { requireSquare: true }), /Non-square PNG rejected/i);
      assert.throws(() => validateSquareIconPng(nonSquare), /Non-square PNG rejected/i);
      return 'Duplicate ICO sizes, missing 256x256 slot & non-square PNG rejection verified';
    },
  },
];
