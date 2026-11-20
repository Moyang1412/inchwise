import { sleep as defaultSleep } from './driver.mjs';

const J = JSON.stringify;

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

const idOf = (url, re) => ((url || '').match(re) || [])[1] || '';

// Each collector finds its post on the creator page. With the post's id (from its link) only that id counts; a title
// only counts when exactly one post has it. 「ID 相同或标题相同」 once took an earlier post of the same title and filed its
// plays under this post's link.
export const platformMetricCollectors = {
  async bilibili(drv, { url, p }) {
    const bvid = idOf(url, /video\/(BV\w+)/);
    const title = p?.title || '';
    const st = await drv.withTab('https://member.bilibili.com/platform/upload-manager/article', (t) => (
      drv.evaluate(t, `fetch('/x/web/archives?status=is_pubing%2Cpubed%2Cnot_pubed&pn=1&ps=50&coop=1',{credentials:'include'}).then(r=>r.json()).then(x=>{const L=(x.data&&x.data.arc_audits||[]);const a=${J(bvid)}?L.find(a=>a.Archive.bvid===${J(bvid)}):((m)=>m.length===1?m[0]:null)(L.filter(a=>a.Archive.title===${J(title)}));return a?a.stat:null})`)
    ));
    return st && { views: st.view, likes: st.like, comments: st.reply, favorites: st.favorite, shares: st.share, extra: { coin: st.coin, danmaku: st.danmaku } };
  },

  async xhs(drv, { url, p }) {
    const id = idOf(url, /explore\/(\w+)/);
    const title = p?.title || '';
    const n = await drv.withTab('https://creator.xiaohongshu.com/new/note-manager', (t) => (
      drv.evaluate(t, `(()=>{const M=[...document.querySelectorAll('.note-card')].filter(c=>{let i='';try{i=JSON.parse(c.getAttribute('data-impression')).noteTarget.value.noteId}catch(e){};return ${J(id)}?i===${J(id)}:((c.querySelector('.note-card__title')||{}).innerText||'').trim()===${J(title)}});const c=M.length===1?M[0]:null;return c?[...c.querySelectorAll('.note-card__stat')].map(e=>e.innerText.trim()):null})()`)
    ), { wait: 12000 });
    return n && n.length >= 5 && {
      views: parseMetricNumber(n[0]),
      comments: parseMetricNumber(n[1]),
      likes: parseMetricNumber(n[2]),
      favorites: parseMetricNumber(n[3]),
      shares: parseMetricNumber(n[4]),
    };
  },

  async douyin(drv, { url, p }) {
    const id = idOf(url, /video\/(\d+)/);
    const title = p?.title || '';
    const sleep = drv.sleep || defaultSleep;
    const st = await drv.withTab('https://creator.douyin.com/creator-micro/content/manage', async (t) => {
      for (let i = 0; i < 15 && !(await drv.evaluate(t, `document.querySelectorAll('[class*=video-card-info]').length`).catch(() => 0)); i++) {
        await sleep(2000);
      }
      await sleep(1500);
      return drv.evaluate(t, `(()=>{const H=[];for(const c of document.querySelectorAll('[class*=video-card-info]')){const k=Object.keys(c).find(k=>k.startsWith('__reactFiber'));let f=c[k];for(let i=0;i<25&&f;i++,f=f.return){const pr=f.memoizedProps;if(!pr)continue;const v=Object.values(pr).find(v=>v&&typeof v==='object'&&v.aweme_id&&v.desc!==undefined);if(v){if(${J(id)}?v.aweme_id===${J(id)}:v.item_title===${J(title)})H.push(v.statistics||null);break;}}}return H.length===1?H[0]:null})()`);
    }, { wait: 6000 });
    return st && { views: st.play_count, likes: st.digg_count, comments: st.comment_count, favorites: st.collect_count, shares: st.share_count };
  },

  async channels(drv, { p }) {
    const first = String(p?.body || p?.shortTitle || '').split('\n')[0].trim().slice(0, 30);
    const n = await drv.withTab('https://channels.weixin.qq.com/platform/post/list', (t) => (
      drv.evaluate(t, `(()=>{const R=document.querySelector('wujie-app')&&document.querySelector('wujie-app').shadowRoot;if(!R)return null;const M=[...R.querySelectorAll('.post-feed-item')].filter(c=>c.innerText.trim().startsWith(${J(first)}));const c=M.length===1?M[0]:null;if(!c)return null;const o={};for(const d of c.querySelectorAll('.data-item')){const k=/eyes/.test(d.innerHTML)?'views':/outlined-like/.test(d.innerHTML)?'likes':/comment/.test(d.innerHTML)?'comments':/icon-share/.test(d.innerHTML)?'shares':/thumb/.test(d.innerHTML)?'recommend':'';if(k)o[k]=d.innerText.trim()}return o})()`)
    ), { wait: 14000 });
    return n && {
      views: parseMetricNumber(n.views),
      likes: parseMetricNumber(n.likes),
      comments: parseMetricNumber(n.comments),
      shares: parseMetricNumber(n.shares),
      extra: { recommend: parseMetricNumber(n.recommend) },
    };
  },

  async youtube(drv, { url, p }) {
    const id = idOf(url, /youtu\.be\/([\w-]+)/);
    const title = p?.title || '';
    const sleep = drv.sleep || defaultSleep;
    const c = await drv.withTab('https://studio.youtube.com/', async (t) => {
      await drv.evaluate(t, `(location.href = location.href.replace(/(\\/channel\\/[^/]+).*/, '$1/videos/upload'), 1)`);
      await sleep(10000);
      return drv.evaluate(t, `(()=>{const M=[...document.querySelectorAll('ytcp-video-row')].filter(r=>{const a=r.querySelector('a[href*="/video/"]');return ${J(id)}?!!(a&&a.href.includes(${J(id)})):((r.querySelector('#video-title')||{}).innerText||'').trim()===${J(title)}});const r=M.length===1?M[0]:null;if(!r)return null;const g=(k)=>((r.querySelector('.tablecell-'+k)||{}).innerText||'').trim();return {views:g('views'),comments:g('comments'),likes:g('likes')}})()`);
    }, { wait: 9000 });
    return c && { views: parseMetricNumber(c.views), comments: parseMetricNumber(c.comments), likes: parseMetricNumber(c.likes) };
  },

  async x(drv, { url }) {
    if (!/status\/\d+/.test(url || '')) return null;
    const label = await drv.withTab(url, (t) => (
      drv.evaluate(t, `(()=>{const a=document.querySelector('article');const g=a&&a.querySelector('[role=group][aria-label]');return g?g.getAttribute('aria-label'):null})()`)
    ), { wait: 10000 });
    if (!label) return null;
    const get = (k) => parseMetricNumber((label.match(new RegExp(`([\\d,.]+[KM]?)\\s+${k}`, 'i')) || [])[1]) ?? 0;
    return { views: get('views?'), likes: get('likes?'), comments: get('repl(?:y|ies)'), favorites: get('bookmarks?'), shares: get('reposts?') };
  },

  async instagram(drv, { url }) {
    const sc = idOf(url, /\/reel\/([\w-]+)/);
    if (!sc) return null;
    const m = await drv.withTab(url, (t) => (
      drv.evaluate(t, `(async()=>{const A='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';let pk=0n;for(const c of ${J(sc)})pk=pk*64n+BigInt(A.indexOf(c));const r=await fetch('/api/v1/media/'+pk+'/info/',{credentials:'include',headers:{'X-IG-App-ID':'936619743392459'}});if(!r.ok)return null;const it=((await r.json()).items||[])[0];return it?{views:it.play_count??it.ig_play_count,likes:it.like_count,comments:it.comment_count,shares:it.reshare_count}:null})()`)
    ), { wait: 6000 });
    return m && { views: m.views ?? null, likes: m.likes ?? null, comments: m.comments ?? null, shares: m.shares ?? null };
  },
};
