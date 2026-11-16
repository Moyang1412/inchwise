// CutLoom 多品牌只读小组件（Scriptable：支持小/中/大桌面与锁屏小组件）
// 仅消费 CutLoom 审批生效（status == active）的统计摘要；未接入会员站时自动折叠不占位。
const MAITIAN = '__MAITIAN_URL__';
const TOKEN = '__WIDGET_TOKEN__';

const C = {
  bg1: Color.dynamic(new Color('#f5f7fa'), new Color('#1c1e22')),
  bg2: Color.dynamic(new Color('#e8edf5'), new Color('#14161a')),
  card: Color.dynamic(new Color('#ffffff', 0.82), new Color('#ffffff', 0.08)),
  ink: Color.dynamic(new Color('#1d1d1f'), new Color('#f2f4f8')),
  dim: Color.dynamic(new Color('#6e6e73'), new Color('#9ca3af')),
  up: Color.dynamic(new Color('#1f8a3d'), new Color('#6ee7b7')),
  down: Color.dynamic(new Color('#c0392b'), new Color('#f87171')),
  accent: Color.dynamic(new Color('#0066cc'), new Color('#60a5fa')),
  gold: Color.dynamic(new Color('#b45309'), new Color('#fbbf24')),
};

const fmt = (n) => (n == null ? '–' : Number(n).toLocaleString('en-US'));
const sign = (n) => (n == null ? '–' : (n > 0 ? '+' : n < 0 ? '−' : '±') + fmt(Math.abs(n)));
const short = (n) => (n == null ? '–' : n >= 1e4 ? `${(n / 1e4).toFixed(n >= 1e5 ? 0 : 1)}万` : fmt(n));
const money = (n) => `¥${fmt(Math.round(n || 0))}`;
const deltaColor = (n) => (n > 0 ? C.up : n < 0 ? C.down : C.dim);

const fam = typeof config !== 'undefined' && config.widgetFamily ? config.widgetFamily : 'medium';
const LOCK = fam.startsWith('accessory');

const fm = FileManager.local();
const cacheDir = fm.cacheDirectory();
const cachePath = (name) => fm.joinPath(cacheDir, `cutloom-widget-${name}`);
const apiUrl = (p) => `${MAITIAN}${p}${p.includes('?') ? '&' : '?'}t=${encodeURIComponent(TOKEN)}`;

async function fetchSummary() {
  try {
    const req = new Request(apiUrl('/api/widget'));
    req.timeoutInterval = 8;
    const d = await req.loadJSON();
    if (!d || !Array.isArray(d.brands)) throw new Error('无效数据结构');
    fm.writeString(cachePath('data.json'), JSON.stringify(d));
    return { data: d, stale: false };
  } catch {
    try {
      return { data: JSON.parse(fm.readString(cachePath('data.json'))), stale: true };
    } catch {
      return { data: null, stale: true };
    }
  }
}

async function fetchCover(w = 480) {
  const path = cachePath('cover.jpg');
  try {
    const req = new Request(apiUrl(`/api/widget/img?w=${w}`));
    req.timeoutInterval = 8;
    const img = await req.loadImage();
    fm.writeImage(path, img);
    return img;
  } catch {
    try {
      return fm.fileExists(path) ? fm.readImage(path) : null;
    } catch {
      return null;
    }
  }
}

function addText(stack, str, size, color = C.ink, weight = 'semibold') {
  const t = stack.addText(String(str));
  t.font = weight === 'heavy' ? Font.heavyRoundedSystemFont(size)
    : weight === 'bold' ? Font.boldRoundedSystemFont(size)
      : Font.mediumRoundedSystemFont(size);
  t.textColor = color;
  t.lineLimit = 1;
  t.minimumScaleFactor = 0.65;
  return t;
}

const [{ data, stale }, coverImg] = await Promise.all([
  fetchSummary(),
  LOCK || fam === 'small' ? Promise.resolve(null) : fetchCover(480),
]);

const w = new ListWidget();
const grad = new LinearGradient();
grad.colors = [C.bg1, C.bg2];
grad.locations = [0, 1];
w.backgroundGradient = grad;
w.refreshAfterDate = new Date(Date.now() + 20 * 60e3);

const brands = data?.brands || [];
const brandDeltaToday = brands.reduce((acc, b) => acc + (b.todayDelta || 0), 0);
const hasAnyToday = brands.some((b) => b.todayDelta != null);

if (!data) {
  w.setPadding(14, 14, 14, 14);
  addText(w, 'CutLoom · 暂不可达', 14, C.ink, 'bold');
  w.addSpacer(4);
  addText(w, '请检查局域网网关与只读口令', 11, C.dim);
} else if (fam === 'accessoryInline') {
  w.addText(`CutLoom ${fmt(data.totalFollowers)} · ${brands.map((b) => `${b.brand.slice(0, 2)}${short(b.totalFollowers)}`).join('/')}`);
} else if (fam === 'accessoryCircular') {
  w.addAccessoryWidgetBackground = true;
  const s = w.addStack();
  s.layoutVertically();
  s.centerAlignContent();
  addText(s, short(data.totalFollowers), 14, C.ink, 'heavy');
  addText(s, hasAnyToday ? sign(brandDeltaToday) : '粉丝', 10, C.dim);
} else if (fam === 'accessoryRectangular') {
  w.addAccessoryWidgetBackground = true;
  w.setPadding(4, 8, 4, 8);
  const top = w.addStack();
  addText(top, `全品牌 ${fmt(data.totalFollowers)}`, 14, C.ink, 'bold');
  top.addSpacer();
  if (hasAnyToday) addText(top, sign(brandDeltaToday), 12, deltaColor(brandDeltaToday), 'bold');
  for (const b of brands.slice(0, 2)) {
    const line = w.addStack();
    addText(line, `${b.brand}：${fmt(b.totalFollowers)}`, 11, C.dim);
    if (b.todayDelta != null) {
      line.addSpacer(6);
      addText(line, sign(b.todayDelta), 11, deltaColor(b.todayDelta), 'bold');
    }
  }
} else if (fam === 'small') {
  w.setPadding(13, 14, 13, 14);
  const hdr = w.addStack();
  addText(hdr, data.name || 'CutLoom', 12, C.accent, 'bold');
  hdr.addSpacer();
  if (stale) addText(hdr, '旧数据', 10, C.down);
  w.addSpacer(6);
  addText(w, '全品牌总粉（已生效）', 10, C.dim);
  addText(w, fmt(data.totalFollowers), 24, C.ink, 'heavy');
  if (hasAnyToday) addText(w, `今日 ${sign(brandDeltaToday)}`, 11, deltaColor(brandDeltaToday), 'bold');
  w.addSpacer();
  for (const b of brands.slice(0, 2)) {
    const r = w.addStack();
    addText(r, b.brand, 10.5, C.dim);
    r.addSpacer();
    addText(r, short(b.totalFollowers), 11, C.ink, 'bold');
  }
} else if (fam === 'medium') {
  w.setPadding(13, 15, 13, 15);
  const hdr = w.addStack();
  addText(hdr, 'CutLoom · 双品牌总览', 12, C.accent, 'bold');
  hdr.addSpacer();
  const stamp = new Date(data.generatedAt);
  addText(hdr, `${stale ? '⚠ ' : ''}${String(stamp.getHours()).padStart(2, '0')}:${String(stamp.getMinutes()).padStart(2, '0')}`, 10.5, stale ? C.down : C.dim);
  w.addSpacer(8);

  const body = w.addStack();
  const left = body.addStack();
  left.layoutVertically();
  addText(left, `全品牌 ${fmt(data.totalFollowers)}`, 22, C.ink, 'heavy');
  if (hasAnyToday) addText(left, `今日净增 ${sign(brandDeltaToday)}`, 11, deltaColor(brandDeltaToday), 'bold');
  left.addSpacer(6);

  for (const b of brands.slice(0, 2)) {
    const row = left.addStack();
    row.centerAlignContent();
    addText(row, b.brand, 11, C.dim);
    row.addSpacer(6);
    addText(row, fmt(b.totalFollowers), 12, C.ink, 'bold');
    if (b.todayDelta != null) {
      row.addSpacer(4);
      addText(row, sign(b.todayDelta), 10.5, deltaColor(b.todayDelta), 'bold');
    }
  }

  body.addSpacer();
  if (data.latestEpisode) {
    const right = body.addStack();
    right.layoutVertically();
    if (coverImg) {
      const imgEl = right.addImage(coverImg);
      imgEl.imageSize = new Size(116, 66);
      imgEl.cornerRadius = 8;
      imgEl.applyFillingContentMode();
      right.addSpacer(4);
    }
    addText(right, `最近播放 ${fmt(data.latestEpisode.totalViews)}`, 11, C.ink, 'bold');
  }
} else {
  // Large dual-brand dashboard + latest episode + optional siteConversion
  w.setPadding(15, 15, 15, 15);
  const hdr = w.addStack();
  addText(hdr, 'CutLoom · 创作台账看板', 14, C.accent, 'bold');
  hdr.addSpacer();
  addText(hdr, `全品牌 ${fmt(data.totalFollowers)}`, 14, C.ink, 'heavy');
  w.addSpacer(10);

  const brandGrid = w.addStack();
  brandGrid.spacing = 8;
  for (const b of brands.slice(0, 2)) {
    const card = brandGrid.addStack();
    card.layoutVertically();
    card.backgroundColor = C.card;
    card.cornerRadius = 12;
    card.setPadding(10, 10, 10, 10);
    addText(card, b.brand, 12, C.accent, 'bold');
    addText(card, fmt(b.totalFollowers), 19, C.ink, 'heavy');
    if (b.todayDelta != null || b.weekDelta != null) {
      addText(card, `日 ${sign(b.todayDelta)} · 周 ${sign(b.weekDelta)}`, 10, C.dim);
    }
    card.addSpacer(4);
    for (const p of (b.platforms || []).filter((x) => x.followers != null).slice(0, 4)) {
      const pr = card.addStack();
      addText(pr, p.platform, 10, C.dim);
      pr.addSpacer();
      addText(pr, short(p.followers), 10.5, C.ink, 'bold');
    }
  }

  if (data.latestEpisode) {
    w.addSpacer(10);
    const epCard = w.addStack();
    epCard.backgroundColor = C.card;
    epCard.cornerRadius = 12;
    epCard.setPadding(10, 10, 10, 10);
    epCard.centerAlignContent();
    if (coverImg) {
      const imgEl = epCard.addImage(coverImg);
      imgEl.imageSize = new Size(104, 59);
      imgEl.cornerRadius = 8;
      imgEl.applyFillingContentMode();
      epCard.addSpacer(10);
    }
    const meta = epCard.addStack();
    meta.layoutVertically();
    addText(meta, `${data.latestEpisode.brand || ''} · 最新一期`, 10.5, C.dim);
    addText(meta, data.latestEpisode.title || '', 12.5, C.ink, 'bold');
    addText(meta, `累计播放 ${fmt(data.latestEpisode.totalViews)} · 点赞 ${fmt(data.latestEpisode.totalLikes)}`, 11, C.ink);
    if (data.latestEpisode.cohortHeadline) addText(meta, data.latestEpisode.cohortHeadline, 10, C.accent);
  }

  if (data.siteConversion) {
    w.addSpacer(8);
    const sc = w.addStack();
    addText(sc, `站点转化 · 注册 ${fmt(data.siteConversion.reg)} · 会员 ${fmt(data.siteConversion.vip)} · ${money(data.siteConversion.revenue)}`, 10.5, C.gold, 'bold');
  }
}

if (config.runsInWidget) Script.setWidget(w);
else await (fam === 'small' ? w.presentSmall() : fam === 'large' ? w.presentLarge() : w.presentMedium());
Script.complete();
