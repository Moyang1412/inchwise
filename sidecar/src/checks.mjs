// Pre-fill deduplication checks & Douyin topic verification ONLY.
// By design (human-in-the-loop boundary), NO auto-submit / publish-click functions exist here.
import { sleep as defaultSleep } from './driver.mjs';

const firstLine = (t) => String(t || '').split('\n')[0].trim();

export async function xExisting(drv, text, { sleep = drv?.sleep || defaultSleep } = {}) {
  const first = firstLine(text);
  if (!first) return null;
  const scheduled = await drv.withTab('https://x.com/compose/post/unsent/scheduled', async (id) => {
    let t = '';
    for (let i = 0; i < 10 && !t; i++) {
      await sleep(3000);
      t = await drv.evaluate(id, `(document.querySelector('[role=dialog]')||{innerText:''}).innerText`);
    }
    return { has: t.includes(first), when: (t.match(/Will send on[^\n]*/) || [''])[0] };
  }, { wait: 2000 });
  if (scheduled?.has) return { state: 'scheduled', detail: scheduled.when };

  const posted = await drv.withTab('https://x.com/home', async (id) => {
    const me = await drv.evaluate(id, `(document.querySelector('a[data-testid=AppTabBar_Profile_Link]')||{}).href||''`);
    if (!me) return null;
    await drv.evaluate(id, `(location.href=${JSON.stringify(me)},1)`);
    await sleep(8000);
    return drv.evaluate(id, `(()=>{const a=[...document.querySelectorAll('article')].find(a=>((a.querySelector('[data-testid=tweetText]')||{}).innerText||'').trim().startsWith(${JSON.stringify(first)}));if(!a)return null;const t=a.querySelector('time');return t&&t.parentElement.href})()`);
  });
  return posted ? { state: 'published', detail: posted, url: posted } : null;
}

export async function ytRows(drv, title, { sleep = drv?.sleep || defaultSleep } = {}) {
  return drv.withTab('https://studio.youtube.com/', async (id) => {
    const url = await drv.evaluate(id, `location.href`);
    const m = String(url || '').match(/channel\/([^/?]+)/);
    if (!m) return null;
    await drv.evaluate(id, `(location.href='https://studio.youtube.com/channel/${m[1]}/videos/upload',1)`);
    for (let i = 0; i < 12; i++) {
      await sleep(5000);
      if (await drv.evaluate(id, `document.querySelectorAll('ytcp-video-row').length`).catch(() => 0)) break;
    }
    return drv.evaluate(id, `[...document.querySelectorAll('ytcp-video-row')].filter(r=>r.innerText.includes(${JSON.stringify(title)})).map(r=>{const t=r.innerText.replace(/\\s+/g,' ');const st=(t.match(/已安排|定时|首播|公开|不公开|私享|草稿|待处理/g)||[]).join('/');const d=(t.match(/\\d{4}年\\d+月\\d+日/)||[''])[0];const a=r.querySelector('a[href*="/video/"]');return (st||'状态未知')+(d?' '+d:'')+(a?' https://youtu.be/'+a.href.split('/video/')[1].split('/')[0]:'')})`);
  }, { wait: 9000 });
}

export async function igExisting(drv, caption, scheduleIso, { sleep = drv?.sleep || defaultSleep } = {}) {
  const snippet = firstLine(caption).slice(0, 32);
  if (!snippet) return null;
  if (scheduleIso) {
    const sch = await drv.withTab('https://www.instagram.com/', async (id) => {
      await drv.evaluate(id, `(()=>{const a=[...document.querySelectorAll('a[href*="scheduled_content"]')][0];if(a)a.click()})()`).catch(() => {});
      await sleep(4000);
      const text = await drv.evaluate(id, `document.body.innerText`).catch(() => '');
      return text.includes(snippet) ? { count: 1, state: 'scheduled', detail: 'Instagram 定时内容里已有这一条' } : null;
    }, { wait: 6000 });
    if (sch) return sch;
  }
  const pub = await drv.withTab('https://www.instagram.com/', async (id) => {
    const href = await drv.evaluate(id, `(()=>{const i=[...document.querySelectorAll('a[href] img[alt]')].find(i=>/的头像|profile picture/i.test(i.alt)&&i.getBoundingClientRect().x<150);return i?i.closest('a').getAttribute('href'):null})()`).catch(() => null);
    if (!href) return null;
    await drv.evaluate(id, `(location.href=${JSON.stringify(href)},1)`);
    await sleep(6000);
    return drv.evaluate(id, `(()=>{const imgs=[...document.querySelectorAll('a[href*="/reel/"] img[alt], a[href*="/p/"] img[alt]')];const m=imgs.find(im=>(im.alt||'').includes(${JSON.stringify(snippet)}));return m?m.closest('a').href:null})()`).catch(() => null);
  }, { wait: 6000 });
  return pub ? { count: 1, state: 'published', detail: 'Instagram 主页已发', url: pub } : null;
}

export async function douyinTopics(drv, tabId) {
  return drv.evaluate(tabId, `[...document.querySelectorAll('[data-mention]')].map(e=>e.textContent.trim().replace(/^#/,''))`);
}
