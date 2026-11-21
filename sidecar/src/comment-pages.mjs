// What runs inside each platform's own page to read a work's comments. Each function is sent to the page as source
// (`fn.toString()`), so it may use only its own argument and the page's globals. They read what the signed-in
// account can see, page by page with a pause between requests, and never write anything.

/// B站: the reply list of one video, newest first, and each comment's 楼中楼.
export async function bilibiliPage({ id, maxPages, maxReplyPages, pause }) {
  const wait = (ms) => new Promise((r) => setTimeout(r, ms + Math.random() * ms * 0.5));
  const j = (u) => fetch(u, { credentials: 'include' }).then((r) => r.json());
  const pick = (x) => ({
    id: String(x.rpid),
    author: (x.member && x.member.uname) || '',
    authorId: String(x.mid || ''),
    text: (x.content && x.content.message) || '',
    time: x.ctime ? new Date(x.ctime * 1000).toISOString() : null,
    likes: typeof x.like === 'number' ? x.like : null,
    ip: ((x.reply_control && x.reply_control.location) || '').replace(/^IP属地：/, ''),
    replyTotal: x.rcount || 0,
    replies: [],
  });
  const view = await j(`https://api.bilibili.com/x/web-interface/view?bvid=${encodeURIComponent(id)}`);
  if (view.code !== 0 || !view.data) return { error: view.message || `code ${view.code}` };
  const aid = view.data.aid;
  const comments = [];
  const seen = new Set();
  let total = null;
  let truncated = false;
  for (let pn = 1; pn <= maxPages; pn++) {
    const r = await j(`https://api.bilibili.com/x/v2/reply?type=1&oid=${aid}&pn=${pn}&ps=20&sort=0`);
    if (r.code !== 0 || !r.data) {
      if (pn === 1) return { error: r.message || `code ${r.code}` };
      break;
    }
    if (r.data.page) total = r.data.page.acount != null ? r.data.page.acount : r.data.page.count;
    const topCount = r.data.page ? r.data.page.count : null;
    const list = [...(pn === 1 && r.data.upper && r.data.upper.top ? [r.data.upper.top] : []), ...(r.data.replies || [])];
    let added = 0;
    for (const x of list) {
      if (seen.has(x.rpid)) continue;
      seen.add(x.rpid);
      comments.push(pick(x));
      added += 1;
    }
    // A page can come back short (B站 folds a comment out of it): only an empty page, or the count reached, is the end.
    if (!(r.data.replies || []).length || !added || (topCount != null && comments.length >= topCount)) break;
    if (pn === maxPages) truncated = true;
    await wait(pause);
  }
  for (const c of comments) {
    if (!c.replyTotal) continue;
    for (let pn = 1; pn <= maxReplyPages; pn++) {
      await wait(pause);
      const r = await j(`https://api.bilibili.com/x/v2/reply/reply?type=1&oid=${aid}&root=${c.id}&pn=${pn}&ps=20`);
      if (r.code !== 0 || !r.data) break;
      const list = r.data.replies || [];
      for (const x of list) c.replies.push({ ...pick(x), replyTotal: 0, replies: undefined });
      if (!list.length || c.replies.length >= c.replyTotal) break;
      if (pn === maxReplyPages) truncated = true;
    }
  }
  return { total, comments, truncated };
}

/// 抖音: the 创作者中心 comment list of one video and each comment's replies. The page signs these requests itself.
export async function douyinPage({ id, maxPages, maxReplyPages, pause }) {
  const wait = (ms) => new Promise((r) => setTimeout(r, ms + Math.random() * ms * 0.5));
  const common = { comment_select_options: '0', sort_options: '0', channel_id: '618', app_id: '2906', aid: '2906', device_platform: 'webapp' };
  const base = '/web/api/third_party/aweme/api/comment/read/aweme/v1/web/comment/list/';
  const j = (path, q) => fetch(`${base}${path}?${new URLSearchParams({ ...common, ...q })}`, { credentials: 'include' }).then((r) => r.json());
  const pick = (c) => ({
    id: String(c.cid),
    author: (c.user && c.user.nickname) || '',
    authorId: String((c.user && (c.user.sec_uid || c.user.uid)) || ''),
    text: c.text || '',
    time: c.create_time ? new Date(c.create_time * 1000).toISOString() : null,
    likes: typeof c.digg_count === 'number' ? c.digg_count : null,
    ip: c.ip_label || '',
    replyTotal: c.reply_comment_total || 0,
    replies: [],
  });
  const comments = [];
  let total = null;
  let truncated = false;
  let cursor = 0;
  for (let page = 1; page <= maxPages; page++) {
    const r = await j('select/', { aweme_id: id, cursor: String(cursor), count: '20' });
    if (r.status_code !== 0) {
      if (page === 1) return { error: r.status_msg || `status ${r.status_code}` };
      break;
    }
    if (typeof r.total === 'number') total = r.total;
    for (const c of r.comments || []) comments.push(pick(c));
    if (!r.has_more || !(r.comments || []).length) break;
    cursor = r.cursor;
    if (page === maxPages) truncated = true;
    await wait(pause);
  }
  for (const c of comments) {
    if (!c.replyTotal) continue;
    let rc = 0;
    for (let page = 1; page <= maxReplyPages; page++) {
      await wait(pause);
      const r = await j('reply/', { item_id: id, comment_id: c.id, cursor: String(rc), count: '20' });
      if (r.status_code !== 0) break;
      for (const x of r.comments || []) c.replies.push({ ...pick(x), replyTotal: 0, replies: undefined });
      if (!r.has_more || !(r.comments || []).length) break;
      rc = r.cursor;
      if (page === maxReplyPages) truncated = true;
    }
  }
  return { total, comments, truncated };
}

/// YouTube: the watch page's comment section through the page's own continuation requests. YouTube gives only
/// 「3天前」-style times; the caller turns them into an approximate date.
export async function youtubePage({ maxPages, maxReplyPages, pause }) {
  const wait = (ms) => new Promise((r) => setTimeout(r, ms + Math.random() * ms * 0.5));
  const find = (o, k, acc = []) => {
    if (o && typeof o === 'object') for (const [kk, v] of Object.entries(o)) { if (kk === k) acc.push(v); find(v, k, acc); }
    return acc;
  };
  const ctx = window.ytcfg && window.ytcfg.get('INNERTUBE_CONTEXT');
  if (!ctx || !window.ytInitialData) return { error: '页面没有加载完' };
  const next = (token) => fetch('/youtubei/v1/next?prettyPrint=false', {
    method: 'POST', credentials: 'include', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ context: ctx, continuation: token }),
  }).then((r) => r.json());
  const sections = find(window.ytInitialData, 'itemSectionRenderer').filter((s) => s.sectionIdentifier === 'comment-item-section');
  let token = (find(sections, 'continuationCommand')[0] || {}).token;
  if (!token) return { total: 0, comments: [], truncated: false, closed: true };
  const entitiesOf = (r) => Object.fromEntries(find(r, 'mutations').flat()
    .filter((m) => m && m.payload && m.payload.commentEntityPayload)
    .map((m) => [m.entityKey, m.payload.commentEntityPayload]));
  const itemsOf = (r) => find(r, 'onResponseReceivedEndpoints').flat()
    .flatMap((e) => ((e.reloadContinuationItemsCommand || e.appendContinuationItemsAction || {}).continuationItems || []));
  const count = (s) => {
    const t = String(s || '').trim().replace(/,/g, '');
    if (!t) return 0;
    const n = parseFloat(t);
    if (Number.isNaN(n)) return null;
    return Math.round(/万/.test(t) ? n * 1e4 : /K/i.test(t) ? n * 1e3 : /M/.test(t) ? n * 1e6 : n);
  };
  const pick = (e) => ({
    id: (e.properties && e.properties.commentId) || '',
    author: ((e.author && e.author.displayName) || '').replace(/^@/, ''),
    authorId: (e.author && e.author.channelId) || '',
    text: (e.properties && e.properties.content && e.properties.content.content) || '',
    time: null,
    timeText: (e.properties && e.properties.publishedTime) || '',
    likes: count(e.toolbar && e.toolbar.likeCountNotliked),
    ip: '',
    replyTotal: count(e.toolbar && e.toolbar.replyCount) || 0,
    replies: [],
  });
  const comments = [];
  let total = null;
  let truncated = false;
  for (let page = 1; token && page <= maxPages; page++) {
    const r = await next(token);
    const ents = entitiesOf(r);
    token = null;
    for (const item of itemsOf(r)) {
      if (item.commentsHeaderRenderer) {
        total = count(find(item.commentsHeaderRenderer.countText, 'text').join(''));
      } else if (item.commentThreadRenderer) {
        const vm = item.commentThreadRenderer.commentViewModel;
        const key = vm && ((vm.commentViewModel || vm).commentKey);
        if (!ents[key]) continue;
        const c = pick(ents[key]);
        c.replyToken = (find(item.commentThreadRenderer.replies, 'continuationCommand')[0] || {}).token || null;
        comments.push(c);
      } else if (item.continuationItemRenderer) {
        token = (find(item.continuationItemRenderer, 'continuationCommand')[0] || {}).token || null;
      }
    }
    if (token && page === maxPages) truncated = true;
    if (token) await wait(pause);
  }
  for (const c of comments) {
    let rt = c.replyToken;
    delete c.replyToken;
    for (let page = 1; rt && page <= maxReplyPages; page++) {
      await wait(pause);
      const r = await next(rt);
      const ents = entitiesOf(r);
      rt = null;
      for (const item of itemsOf(r)) {
        // Replies come one per item, as a bare view model or wrapped like a thread.
        const vm = (item.commentThreadRenderer || item).commentViewModel;
        const key = vm && ((vm.commentViewModel || vm).commentKey);
        if (key && ents[key]) c.replies.push({ ...pick(ents[key]), replyTotal: 0, replies: undefined });
        else if (item.continuationItemRenderer) rt = (find(item.continuationItemRenderer, 'continuationCommand')[0] || {}).token || null;
      }
      if (rt && page === maxReplyPages) truncated = true;
    }
  }
  return { total, comments, truncated };
}

/// 小红书: its comment API refuses requests the page didn't make itself (「当前账号存在异常」), so this only reads
/// what the open note page loaded, scrolling for more and pressing 「展开」 under a comment the way a reader would.
export async function xhsPage({ id, maxRounds, pause }) {
  const wait = (ms) => new Promise((r) => setTimeout(r, ms + Math.random() * ms * 0.5));
  const unwrap = (v) => (v && (v._rawValue || v._value || v.value)) || v;
  const state = () => {
    const map = unwrap(window.__INITIAL_STATE__ && window.__INITIAL_STATE__.note && window.__INITIAL_STATE__.note.noteDetailMap);
    const detail = map && map[id];
    return detail && unwrap(detail.comments);
  };
  for (let i = 0; i < 20 && !(state() && state().firstRequestFinish); i++) await wait(500);
  if (!state()) return { error: '笔记页没有打开（可能需要重新登录，或这条笔记不可见）' };
  for (let round = 0; round < maxRounds; round++) {
    let acted = false;
    const more = [...document.querySelectorAll('.show-more, .reply-container .show-more')]
      .filter((el) => /展开|更多回复/.test(el.textContent || '') && el.offsetParent !== null);
    if (more.length) { more[0].click(); acted = true; }
    else if (state().hasMore) {
      const scroller = document.querySelector('.note-scroller') || document.scrollingElement;
      scroller.scrollTop = scroller.scrollHeight;
      acted = true;
    }
    if (!acted) break;
    await wait(pause);
  }
  const pick = (c) => ({
    id: String(c.id),
    author: (c.userInfo && c.userInfo.nickname) || '',
    authorId: (c.userInfo && c.userInfo.userId) || '',
    text: c.content || '',
    time: c.createTime ? new Date(Number(c.createTime)).toISOString() : null,
    likes: c.likeCount != null && c.likeCount !== '' && !Number.isNaN(Number(c.likeCount)) ? Number(c.likeCount) : null,
    ip: c.ipLocation || '',
    replyTotal: Number(c.subCommentCount || 0),
    replies: [],
  });
  const s = state();
  const comments = (unwrap(s.list) || []).map((c) => {
    const top = pick(c);
    top.replies = (unwrap(c.subComments) || []).map((x) => ({ ...pick(x), replyTotal: 0, replies: undefined }));
    return top;
  });
  const truncated = !!s.hasMore || comments.some((c) => c.replies.length < c.replyTotal);
  return { total: null, comments, truncated };
}

/// 小红书 notes open only with the token the 创作中心 list hands out: page through it for the ids asked about.
export async function xhsTokensPage({ ids, maxPages, pause }) {
  const wait = (ms) => new Promise((r) => setTimeout(r, ms + Math.random() * ms * 0.5));
  const wanted = new Set(ids);
  const tokens = {};
  for (let page = 0; page < maxPages && Object.keys(tokens).length < wanted.size; page++) {
    const path = `/api/galaxy/v2/creator/note/user/posted?tab=0&page=${page}`;
    const sign = window._webmsxyw ? window._webmsxyw(path, undefined) : null;
    const headers = sign ? { 'x-s': sign['X-s'], 'x-t': String(sign['X-t']) } : {};
    const r = await fetch(path, { credentials: 'include', headers }).then((x) => x.json());
    const notes = (r && r.data && r.data.notes) || [];
    if (r.code !== 0) return { error: r.msg || `code ${r.code}`, tokens };
    for (const n of notes) if (wanted.has(n.id)) tokens[n.id] = { token: n.xsec_token, source: n.xsec_source || 'pc_creatormng' };
    if (!notes.length || r.data.page === -1) break;
    await wait(pause);
  }
  return { tokens };
}
