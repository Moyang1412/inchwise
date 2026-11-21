// Follower history read inside a platform's own signed-in page (sent as source, like comment-pages.mjs: each
// function may use only its argument and the page's globals). Read only; one or two requests each.

/// 抖音 创作者中心: the daily follower total for the last 30 days (the most the data center hands out).
export async function douyinFansPage() {
  const r = await fetch('/janus/douyin/creator/data/overview/dashboard/fans?recent_days=30', { credentials: 'include' })
    .then((x) => (x.ok === false ? { status_code: -1, status_msg: `HTTP ${x.status}` } : x.json()));
  if (r.status_code !== 0) return { error: r.status_msg || `status ${r.status_code}` };
  const total = (r.metrics || []).find((m) => m.english_metric_name === 'total_fans_cnt');
  if (!total) return { error: '粉丝数据里没有总粉丝量' };
  const days = (total.trends || [])
    // A day without a value is missing, not 0 (Number(null) is 0).
    .filter((t) => /^\d{8}$/.test(String(t.date_time)) && t.value != null && t.value !== '' && Number.isFinite(Number(t.value)))
    .map((t) => {
      const d = String(t.date_time);
      return { day: `${d.slice(0, 4)}-${d.slice(4, 6)}-${d.slice(6, 8)}`, total: Number(t.value) };
    });
  return { days };
}

/// YouTube Studio: each day's net subscriber change for the last `days` days, and the lifetime net (the count on
/// the last day analytics has). Studio signs its own analytics requests, so this opens 数据分析 the way a click
/// would and asks the same endpoint, with the page's own headers, for one more table.
export async function youtubeSubscribersPage({ days = 90 }) {
  let seen = null;
  const pageFetch = window.fetch;
  const open = XMLHttpRequest.prototype.open;
  const setHeader = XMLHttpRequest.prototype.setRequestHeader;
  const send = XMLHttpRequest.prototype.send;
  const isJoin = (u) => /\/youtubei\/v1\/yta_web\/join/.test(String(u || ''));
  // Only the analytics request is noted, kept off the request objects, and the page's own functions come back the
  // moment it is seen.
  const notes = new WeakMap();
  const restore = () => {
    window.fetch = pageFetch;
    Object.assign(XMLHttpRequest.prototype, { open, setRequestHeader: setHeader, send });
  };
  const found = (request) => { if (!seen) { seen = request; restore(); } };
  window.fetch = function (input, init) {
    const isRequest = typeof Request !== 'undefined' && input instanceof Request;
    const u = isRequest ? input.url : String(input && input.url ? input.url : input);
    if (isJoin(u) && !seen) {
      if (init && typeof init.body === 'string') found({ url: u, headers: init.headers, body: init.body });
      else if (isRequest) input.clone().text().then((body) => found({ url: u, headers: input.headers, body })).catch(() => {});
    }
    return pageFetch.apply(this, arguments);
  };
  XMLHttpRequest.prototype.open = function (m, u) { if (isJoin(u)) notes.set(this, { url: u, headers: {} }); return open.apply(this, arguments); };
  XMLHttpRequest.prototype.setRequestHeader = function (k, v) { const n = notes.get(this); if (n) n.headers[k] = v; return setHeader.apply(this, arguments); };
  XMLHttpRequest.prototype.send = function (b) {
    const n = notes.get(this);
    if (n && typeof b === 'string') found({ ...n, body: b });
    return send.apply(this, arguments);
  };
  try {
    // Studio's own links only (「/channel/…」): the public channel page would reload the tab and end this read.
    const find = (re) => [...document.querySelectorAll('a[href^="/channel/"]')].find((a) => re.test(a.getAttribute('href') || ''));
    const link = find(/\/channel\/[^/]+\/analytics/);
    if (!link) return { error: '没找到「数据分析」入口' };
    const channel = (link.getAttribute('href').match(/\/channel\/([^/]+)/) || [])[1];
    // Any of Studio's analytics requests will do (only its headers and context are reused). One visit sometimes
    // sends none (it answered from cache): go back to 信息中心 and in again, a few times at most.
    for (let attempt = 0; attempt < 4 && !seen; attempt++) {
      const target = attempt % 2 === 0 ? find(/\/channel\/[^/]+\/analytics/) : find(/^\/channel\/[^/]+(\/dashboard)?\/?$/);
      if (target) target.click();
      for (let i = 0; i < 40 && !seen; i++) await new Promise((r) => setTimeout(r, 500));
    }
    if (!seen) return { error: '数据分析没有加载出来' };
    const dayId = (d) => Number(d.toISOString().slice(0, 10).replace(/-/g, ''));
    const query = (timeRange, dimensions) => ({ query: {
      dimensions, metrics: [{ type: 'SUBSCRIBERS_NET_CHANGE' }],
      restricts: [{ dimension: { type: 'USER' }, inValues: [channel] }], orders: [], timeRange,
      currency: 'USD', returnDataInNewFormat: true, limitedToBatchedData: false,
    } });
    const body = JSON.parse(seen.body);
    // Both tables end on the same day, so the lifetime count is the count on the daily table's last day (an
    // unbounded total could already include days the daily table doesn't have yet).
    const end = dayId(new Date());
    body.nodes = [
      { key: 'daily', value: query({ dateIdRange: { inclusiveStart: dayId(new Date(Date.now() - (days + 2) * 86400e3)), exclusiveEnd: end } }, [{ type: 'DAY' }]) },
      { key: 'lifetime', value: query({ dateIdRange: { inclusiveStart: 20050101, exclusiveEnd: end } }, []) },
    ];
    delete body.connectors;
    const headers = seen.headers instanceof Headers ? Object.fromEntries(seen.headers.entries()) : seen.headers;
    const res = await pageFetch(seen.url, { method: 'POST', credentials: 'include', headers, body: JSON.stringify(body) })
      .then((x) => (x.ok === false ? { error: { message: `HTTP ${x.status}` } } : x.json()));
    if (res.error) return { error: `YouTube ${res.error.code || ''} ${res.error.message || ''}`.trim() };
    const table = (key) => ((res.results || []).find((x) => x.key === key) || {}).value;
    const values = (t) => ((((t || {}).resultTable || {}).metricColumns || [])[0] || {}).counts?.values || [];
    const ids = ((((table('daily') || {}).resultTable || {}).dimensionColumns || [])[0] || {}).dateIds?.values || [];
    const nets = values(table('daily'));
    const lifetime = values(table('lifetime'))[0];
    if (!Number.isFinite(Number(lifetime)) || ids.length !== nets.length) return { error: '数据分析的订阅数表格读不懂' };
    return {
      lifetime: Number(lifetime),
      days: ids.map((id, i) => {
        const d = String(id);
        return { day: `${d.slice(0, 4)}-${d.slice(4, 6)}-${d.slice(6, 8)}`, net: Number(nets[i]) || 0 };
      }),
    };
  } finally {
    restore();
  }
}

/// Each day's count from YouTube's nets: the lifetime net is the count on the last day analytics has; walking back,
/// a day's count is the next day's minus the next day's change.
export function youtubeTotals({ lifetime, days }) {
  const sorted = [...(days || [])].sort((a, b) => (a.day < b.day ? -1 : 1));
  const out = [];
  let running = lifetime;
  for (let i = sorted.length - 1; i >= 0; i--) {
    out.unshift({ day: sorted[i].day, total: Math.max(0, running) });
    running -= sorted[i].net;
  }
  return out;
}
