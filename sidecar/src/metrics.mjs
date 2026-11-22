// Parse localized compact counts such as "1.2万", "6,017", "5.3K", "1.4M"
export function parseMetricNumber(s) {
  if (s == null) return null;
  if (typeof s === 'number' && Number.isFinite(s)) return Math.round(s);
  const cleaned = String(s).replace(/,/g, '').trim();
  const m = cleaned.match(/^([\d.]+)\s*(万|亿|K|M|w)?/i);
  if (!m) return null;
  const mult = { '万': 1e4, w: 1e4, '亿': 1e8, k: 1e3, m: 1e6 }[(m[2] || '').toLowerCase()] || 1;
  return Math.round(parseFloat(m[1]) * mult);
}
