import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const SIDECAR_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export const SLUG_TO_CN = {
  bilibili: 'B站',
  xhs: '小红书',
  douyin: '抖音',
  channels: '视频号',
  youtube: 'YouTube',
  x: 'X',
  instagram: 'Instagram',
};

export const CN_TO_SLUG = Object.fromEntries(Object.entries(SLUG_TO_CN).map(([slug, cn]) => [cn, slug]));

export const ALL_PLATFORMS = ['bilibili', 'xhs', 'douyin', 'channels', 'youtube', 'x', 'instagram'];

export const LOGIN_PAGES = {
  bilibili: 'https://member.bilibili.com/platform/upload/video/frame',
  xhs: 'https://creator.xiaohongshu.com/publish/publish?source=official&target=video',
  douyin: 'https://creator.douyin.com/creator-micro/content/upload',
  channels: 'https://channels.weixin.qq.com/platform/post/create',
  youtube: 'https://studio.youtube.com/',
  x: 'https://x.com/home',
  instagram: 'https://www.instagram.com/',
};

export function expandHome(p) {
  if (!p) return '';
  return p.startsWith('~/') ? path.join(os.homedir(), p.slice(2)) : p;
}

export function isExecutableFile(file) {
  try {
    fs.accessSync(file, fs.constants.X_OK);
    return fs.statSync(file).isFile();
  } catch {
    return false;
  }
}

export function resolveInchwiseBin(configuredBin, projectDir = path.resolve(SIDECAR_ROOT, '..')) {
  const distDirs = ['dist-next', 'dist'].map((dir) => path.join(projectDir, dir));
  const currentBins = distDirs.map((dir) => path.join(dir, 'Inchwise.app', 'Contents', 'MacOS', 'Inchwise'));
  // CutLoom.app holding either executable name: builds from before the bundle was renamed Inchwise.app.
  const legacyBins = distDirs.flatMap((dir) => ['CutLoom', 'Inchwise'].map((exe) => path.join(dir, 'CutLoom.app', 'Contents', 'MacOS', exe)));
  const configured = expandHome(configuredBin);
  // Existing config files may still contain the former bundled default, or a build path left behind when the
  // project folder was renamed (media-workbench → inchwise). Both mean "the build in this project", so look again.
  const staleBuild = configured && !isExecutableFile(configured) && BUILD_PATH.test(path.resolve(configured));
  if (configured && !staleBuild && !legacyBins.includes(path.resolve(configured))) return configured;
  return [...currentBins, ...legacyBins].find(isExecutableFile) || currentBins[0];
}

// An app build this project writes: …/dist[-next]/{Inchwise,CutLoom}.app/Contents/MacOS/{Inchwise,CutLoom}.
const BUILD_PATH = /\/dist(-next)?\/(Inchwise|CutLoom)\.app\/Contents\/MacOS\/(Inchwise|CutLoom)$/;

// Settings and variables were named after CutLoom before 3.0; the new name wins and the old one still works.
const firstSet = (...values) => values.find((v) => typeof v === 'string' && v.trim() !== '') || '';

export function loadConfig(configPath = process.env.SIDECAR_CONFIG) {
  const candidates = [
    configPath,
    path.join(SIDECAR_ROOT, 'config.json'),
    path.join(SIDECAR_ROOT, 'config.example.json'),
  ].filter(Boolean);

  let raw = {};
  for (const p of candidates) {
    if (fs.existsSync(p)) {
      raw = JSON.parse(fs.readFileSync(p, 'utf8'));
      break;
    }
  }

  const pluginDir = expandHome(process.env.SIDECAR_PLUGIN_DIR || raw.pluginDir || '~/Project/mdldm-maitian-publisher');
  const inchwiseBin = expandHome(firstSet(process.env.INCHWISE_BIN, process.env.CUTLOOM_BIN))
    || resolveInchwiseBin(firstSet(raw.inchwiseBin, raw.cutloomBin));
  const inchwiseRoot = expandHome(firstSet(process.env.INCHWISE_ROOT, process.env.CUTLOOM_ROOT, raw.inchwiseRoot, raw.cutloomRoot));

  const rawProfiles = raw.profiles || {};
  const profiles = {};
  for (const [brand, entry] of Object.entries(rawProfiles)) {
    profiles[brand] = {
      brand,
      key: entry.key || (brand.includes('莫扬') ? 'moyang' : 'modian'),
      chromePort: Number(entry.chromePort || (brand.includes('莫扬') ? 9334 : 9333)),
      userDataDir: expandHome(entry.userDataDir || `~/Library/Application Support/CutLoomSidecar/profiles/${entry.key || (brand.includes('莫扬') ? 'moyang' : 'modian')}`),
      xHandle: entry.xHandle || '',
    };
  }
  // The two built-in browsers, unless a profile already uses that browser under its own name (积微 calls the
  // second brand 「莫扬Moyang」); a second entry on the same port and folder would fight the first one.
  const builtIns = [['墨点实验室', 'modian', 9333], ['莫扬Moyang', 'moyang', 9334]];
  for (const [brand, key, chromePort] of builtIns) {
    if (profiles[brand] || Object.values(profiles).some((p) => p.key === key)) continue;
    profiles[brand] = {
      brand,
      key,
      chromePort,
      userDataDir: expandHome(`~/Library/Application Support/CutLoomSidecar/profiles/${key}`),
      xHandle: '',
    };
  }

  return {
    ...raw,
    driver: process.env.SIDECAR_DRIVER || raw.driver || 'direct',
    pluginDir,
    inchwiseBin,
    inchwiseRoot,
    chromeBin: expandHome(raw.chromeBin || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'),
    defaultBrand: raw.defaultBrand || '墨点实验室',
    profiles,
    batches: raw.batches || [['bilibili', 'douyin'], ['xhs', 'channels'], ['youtube', 'x', 'instagram']],
    keepAlive: raw.keepAlive || ['channels', 'bilibili'],
    keepAliveMinutes: Number(raw.keepAliveMinutes || 60),
    sampleHours: Number(raw.sampleHours || 6),
    feishuWebhook: process.env.FEISHU_WEBHOOK || raw.feishuWebhook || '',
    web: {
      host: '0.0.0.0',
      port: 8787,
      widgetToken: '',
      owner: '墨点实验室 · 莫扬',
      avatar: '',
      tunnelEnabled: false,
      ...(raw.web || {}),
      name: raw.web?.name && raw.web.name !== 'CutLoom' ? raw.web.name : '积微',
    },
  };
}

/// Names the browsers went by before: an episode or a command that still says 「莫扬」 means the 莫扬Moyang browser.
const LEGACY_KEYS = { 莫扬: 'moyang' };

export function resolveBrandProfile(brandOrKey, config) {
  const clean = (brandOrKey || '').trim() || config.defaultBrand || '墨点实验室';
  if (config.profiles[clean]) return config.profiles[clean];
  const all = Object.values(config.profiles);
  const byKey = all.find((p) => p.key === clean) || (LEGACY_KEYS[clean] && all.find((p) => p.key === LEGACY_KEYS[clean]));
  if (byKey) return byKey;
  // Part of a name only when it points at one browser: 「莫扬」 shouldn't pick 「莫扬工作室」 because it's listed first.
  const partial = all.filter((p) => p.brand.includes(clean));
  if (partial.length === 1) return partial[0];
  if (partial.length > 1) throw new Error(`「${clean}」能对上多个品牌 Chrome Profile：${partial.map((p) => p.brand).join(' / ')}，请写全名`);
  throw new Error(`未找到品牌 Chrome Profile 配置：${clean}（可选：${Object.keys(config.profiles).join(' / ')}）`);
}

/// Whether a stored brand name (an episode's, possibly from before a rename) is the same browser as `profile`.
export function sameBrowser(brandName, profile, config) {
  if (!brandName || brandName === profile.brand) return true;
  try { return resolveBrandProfile(brandName, config).key === profile.key; } catch { return false; }
}
