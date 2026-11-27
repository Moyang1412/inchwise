import assert from 'node:assert/strict';
import http from 'node:http';
import {
  auditSketchbookPage,
  buildSketchbookCss,
  loadDomainBFixtures,
  openDomainBPage,
} from '../../lib/domain-b-visual-ext.mjs';
import { buildAppSeedFromDomainBWorkspace } from '../../lib/app-mock-bridge.mjs';
import { createWidgetRequestHandler } from '../../../../sidecar/src/widget-server.mjs';

function buildTodayHtml(workspace, mockUrls) {
  const total = workspace.accounts.reduce((acc, a) => acc + a.followers, 0);
  const delta = workspace.accounts.reduce((acc, a) => acc + a.todayDelta, 0);
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="light">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar">
        <div style="font-weight:700;">积微 Inchwise</div>
        <button type="button" class="chip active">今天</button>
        <button type="button" class="chip">账号</button>
        <button type="button" class="chip">设置</button>
      </aside>
      <main class="main-stage" data-testid="today-page">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <header class="row-flex" style="justify-content:space-between;">
            <div>
              <h1 style="margin:0;">今天 · 2026-11-26</h1>
              <div class="row-flex" data-testid="health-bar" style="margin-top:6px;">
                <span class="chip">粉丝采集正常</span>
                <span class="chip">网关：Monid</span>
                <span class="chip">待审快照：${workspace.pendingSnapshots.length}</span>
              </div>
            </div>
            <button type="button" id="refreshBtn" class="btn-primary" data-primary="true" data-testid="today-refresh">刷新数据</button>
          </header>

          <section class="sketch-card" data-card>
            <div class="row-flex" style="justify-content:space-between;">
              <div>
                <div class="muted">全平台总粉丝</div>
                <div style="font-size:30px;font-weight:700;" data-stat id="heroTotal" data-testid="today-hero-total">${total.toLocaleString('en-US')}</div>
                <div class="muted tabular-nums" data-stat data-testid="today-hero-delta">今日 +${delta}</div>
              </div>
              <div class="row-flex">
                <button type="button" class="chip active" data-period="7">7 天</button>
                <button type="button" class="chip" data-period="30">30 天</button>
                <button type="button" class="chip" data-period="90">90 天</button>
                <button type="button" class="chip active" id="modeToggleBtn" data-testid="chart-mode-toggle">增量</button>
              </div>
            </div>
            <div id="chartArea" data-testid="today-trend-chart" style="margin-top:12px;">
              <svg width="560" height="80" viewBox="0 0 560 80" role="img" aria-label="trend-chart">
                <polyline fill="none" stroke="var(--brand-blue)" stroke-width="2" points="10,64 120,52 240,46 360,34 480,22 550,14"/>
              </svg>
            </div>
            <div class="muted tabular-nums" data-stat data-testid="today-milestone" style="margin-top:8px;">
              里程碑目标 ${workspace.milestone.target.toLocaleString('en-US')} · 连续增长 ${workspace.milestone.streakDays} 天 · 预计 ${workspace.milestone.etaDays} 天达成
            </div>
          </section>

          <section class="grid-cards" data-testid="today-platform-cards">
            ${workspace.accounts.map((a) => `
              <div class="sketch-card" data-card data-platform-card="${a.platform}">
                <div class="row-flex" style="justify-content:space-between;">
                  <strong>${a.platform}</strong>
                  <button type="button" class="chip" data-peek-btn="${a.id}">速览</button>
                </div>
                <div class="muted">${a.displayName}</div>
                <div style="font-size:20px;font-weight:700;" data-stat>${a.followers.toLocaleString('en-US')}</div>
              </div>
            `).join('')}
          </section>

          <div id="peekPopover" class="sketch-card" data-card data-testid="platform-peek" hidden></div>

          <section class="sketch-card" data-card data-testid="today-insights">
            <strong>今日洞察</strong>
            <ul>${workspace.insights.map((i) => `<li>${i}</li>`).join('')}</ul>
          </section>

          <section class="sketch-card" data-card data-testid="today-recent-works">
            <strong>近期作品</strong>
            <ul>${workspace.recentWorks.map((w) => `<li>${w.platform} · ${w.title} (<span data-stat>${w.views}</span>)</li>`).join('')}</ul>
          </section>
          <div id="refreshStatus" class="muted" data-testid="today-refresh-status">idle</div>
        </div>
      </main>
    </div>
    <script>
      const MONID_BASE = ${JSON.stringify(mockUrls.monid || '')};
      let chartMode = 'delta';
      document.querySelectorAll('[data-period]').forEach((btn) => {
        btn.addEventListener('click', () => {
          document.querySelectorAll('[data-period]').forEach((b) => b.classList.remove('active'));
          btn.classList.add('active');
          document.getElementById('chartArea').setAttribute('data-active-period', btn.dataset.period);
        });
      });
      document.getElementById('modeToggleBtn')?.addEventListener('click', (e) => {
        chartMode = chartMode === 'delta' ? 'total' : 'delta';
        e.target.textContent = chartMode === 'delta' ? '增量' : '总量';
        document.getElementById('chartArea').setAttribute('data-active-mode', chartMode);
      });
      document.querySelectorAll('[data-peek-btn]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const pop = document.getElementById('peekPopover');
          pop.hidden = false;
          pop.textContent = '平台速览详情：' + btn.dataset.peekBtn;
        });
      });
      document.getElementById('refreshBtn')?.addEventListener('click', async () => {
        const res = await fetch(MONID_BASE + '/v1/run', {
          method: 'POST',
          headers: { Authorization: 'Bearer monid_mock_placeholder_0001', 'Content-Type': 'application/json' },
          body: JSON.stringify({
            provider: 'tikhub',
            endpoint: '/api/v1/bilibili/web/fetch_user_relation_stat',
            input: { queryParams: { vmid: '10000001' } }
          })
        });
        const run = await res.json();
        const poll1 = await fetch(MONID_BASE + '/v1/runs/' + run.runId, {
          headers: { Authorization: 'Bearer monid_mock_placeholder_0001' }
        });
        const terminal = await poll1.json();
        if (terminal.status === 'COMPLETED' && terminal.output) {
          document.getElementById('refreshStatus').textContent = 'refreshed-' + terminal.output.follower;
        }
      });
    </script>
  </body>
  </html>`;
}

function buildAccountsHtml(workspace) {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="light">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar" data-testid="accounts-tree">
        <div style="font-weight:700;">品牌 / 账号树</div>
        <div id="treeContainer"></div>
      </aside>
      <main class="main-stage" data-testid="accounts-page">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <header class="row-flex" style="justify-content:space-between;">
            <h1 style="margin:0;">账号管理</h1>
            <button type="button" id="openCsvBtn" data-testid="open-csv-modal">CSV 导入</button>
          </header>

          <section class="sketch-card" data-card>
            <strong>手工补录快照 (万/w/千/k)</strong>
            <div class="row-flex" style="margin-top:8px;">
              <input id="manualDate" type="text" value="2026-11-26" aria-label="日期" />
              <input id="manualFollowers" data-testid="manual-followers-input" type="text" placeholder="如 1.2万 / 1.5w / 2千" aria-label="粉丝数" />
              <button type="button" id="manualSaveBtn" class="btn-primary" data-primary="true" data-testid="manual-save-btn">保存快照</button>
            </div>
            <div id="manualResult" data-testid="manual-result" class="muted" style="margin-top:6px;"></div>
            <div id="historyList" data-testid="snapshot-history" class="tabular-nums" data-stat style="margin-top:6px;">当前粉丝：12450</div>
          </section>

          <section class="sketch-card" data-card data-testid="pending-review-panel">
            <strong>待审代理快照</strong>
            <div id="pendingList" style="margin-top:8px;"></div>
          </section>

          <section class="sketch-card" data-card id="csvPanel" data-testid="csv-import-panel" hidden>
            <strong>CSV 批量导入预览</strong>
            <textarea id="csvTextarea" data-testid="csv-textarea" rows="4" style="width:100%;margin-top:8px;">${workspace.csvValid}</textarea>
            <div class="row-flex" style="margin-top:8px;">
              <button type="button" id="csvPreviewBtn" data-testid="csv-preview-btn">解析预览</button>
              <button type="button" id="csvCommitBtn" data-testid="csv-commit-btn">确认导入</button>
            </div>
            <div id="csvPreviewSummary" data-testid="csv-preview-summary" class="muted" style="margin-top:6px;"></div>
          </section>
        </div>
      </main>
    </div>
    <script>
      let accounts = ${JSON.stringify(workspace.accounts)};
      let deletedStack = [];
      let pending = ${JSON.stringify(workspace.pendingSnapshots)};
      let currentFollowers = accounts[0].followers;

      function parseChineseNumber(raw) {
        const s = String(raw || '').replace(/[\\u3000\\u00A0,\\uff0c]/g, '').trim();
        if (!s || s.startsWith('-')) return { ok: false, error: '无效数值' };
        let mult = 1, hasUnit = false, body = s;
        if (/[万wW]$/.test(body)) { mult = 10000; hasUnit = true; body = body.slice(0, -1); }
        else if (/[千kK]$/.test(body)) { mult = 1000; hasUnit = true; body = body.slice(0, -1); }
        if (!/^\\d+(?:\\.\\d+)?$/.test(body)) return { ok: false, error: '格式无效' };
        if (!hasUnit && body.includes('.')) return { ok: false, error: '无单位小数无效' };
        const val = Math.round(Number(body) * mult);
        if (!Number.isFinite(val) || val > 1000000000000) return { ok: false, error: '超出上限' };
        return { ok: true, value: val };
      }

      function renderTree() {
        const host = document.getElementById('treeContainer');
        host.innerHTML = accounts.map((a) =>
          '<div class="row-flex" style="justify-content:space-between;margin-top:6px;">' +
            '<span>' + a.brand + ' · ' + a.platform + '</span>' +
            '<button type="button" data-del-id="' + a.id + '">删除</button>' +
          '</div>'
        ).join('');
        host.querySelectorAll('[data-del-id]').forEach((btn) => {
          btn.addEventListener('click', () => {
            const idx = accounts.findIndex((a) => a.id === btn.dataset.delId);
            if (idx >= 0) {
              deletedStack.push({ idx, item: accounts[idx] });
              accounts.splice(idx, 1);
              renderTree();
            }
          });
        });
      }

      function renderPending() {
        const host = document.getElementById('pendingList');
        host.innerHTML = pending.map((p) =>
          '<div class="row-flex" data-pending-id="' + p.id + '" style="justify-content:space-between;margin-top:6px;">' +
            '<span>' + (p.kind === 'willInsert' ? '将新增' : '将覆盖') + ' · ' + p.date + ' · <strong data-stat>' + p.followers + '</strong></span>' +
            '<div class="row-flex">' +
              '<button type="button" data-approve="' + p.id + '">采纳</button>' +
              '<button type="button" data-reject="' + p.id + '">拒绝</button>' +
            '</div>' +
          '</div>'
        ).join('') || '<div class="muted">暂无待审记录</div>';
        host.querySelectorAll('[data-approve]').forEach((b) => b.addEventListener('click', () => {
          const item = pending.find((x) => x.id === b.dataset.approve);
          if (item) {
            currentFollowers = item.followers;
            document.getElementById('historyList').textContent = '当前粉丝：' + currentFollowers;
            pending = pending.filter((x) => x.id !== item.id);
            renderPending();
          }
        }));
        host.querySelectorAll('[data-reject]').forEach((b) => b.addEventListener('click', () => {
          pending = pending.filter((x) => x.id !== b.dataset.reject);
          renderPending();
        }));
      }

      document.getElementById('manualSaveBtn').addEventListener('click', () => {
        const parsed = parseChineseNumber(document.getElementById('manualFollowers').value);
        const out = document.getElementById('manualResult');
        if (!parsed.ok) {
          out.textContent = '拒绝写入：' + parsed.error;
          return;
        }
        currentFollowers = parsed.value;
        out.textContent = '已解析保存：' + parsed.value;
        document.getElementById('historyList').textContent = '当前粉丝：' + currentFollowers;
      });

      window.addEventListener('keydown', (e) => {
        if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z' && deletedStack.length > 0) {
          const last = deletedStack.pop();
          accounts.splice(last.idx, 0, last.item);
          renderTree();
        }
      });

      function parseCsvRows(rawText) {
        const lines = String(rawText || '').trim().split(/\\r?\\n/).filter((l) => l.trim().length > 0);
        if (lines.length < 2) return { ok: false, error: 'CSV 至少需要表头与 1 行数据', rows: [] };
        const headers = lines[0].split(',').map((h) => h.trim());
        const dateIdx = headers.indexOf('日期');
        const folIdx = headers.indexOf('粉丝数');
        if (dateIdx < 0 || folIdx < 0) return { ok: false, error: '缺少必填列（日期/粉丝数）', rows: [] };
        if (new Set(headers).size !== headers.length) return { ok: false, error: '存在重复列名', rows: [] };
        const rows = [];
        for (let i = 1; i < lines.length; i += 1) {
          const cols = lines[i].split(',').map((c) => c.trim());
          const date = cols[dateIdx] || '';
          const parsed = parseChineseNumber(cols[folIdx] || '');
          if (!/^\\d{4}-\\d{2}-\\d{2}$/.test(date) || !parsed.ok) {
            return { ok: false, error: '第 ' + (i + 1) + ' 行数据无效', rows: [] };
          }
          rows.push({ date, followers: parsed.value });
        }
        return { ok: true, rows };
      }

      document.getElementById('openCsvBtn').addEventListener('click', () => {
        document.getElementById('csvPanel').hidden = false;
      });
      document.getElementById('csvPreviewBtn').addEventListener('click', () => {
        const res = parseCsvRows(document.getElementById('csvTextarea').value);
        document.getElementById('csvPreviewSummary').textContent = res.ok
          ? ('预览成功：将新增 ' + res.rows.length + ' 行')
          : ('预览失败：' + res.error);
      });
      document.getElementById('csvCommitBtn').addEventListener('click', () => {
        const res = parseCsvRows(document.getElementById('csvTextarea').value);
        if (!res.ok) {
          document.getElementById('csvPreviewSummary').textContent = '提交拒绝：' + res.error;
          return;
        }
        currentFollowers = res.rows[res.rows.length - 1].followers;
        const summary = res.rows.map((r) => r.date + '(' + r.followers + ')').join(', ');
        document.getElementById('historyList').textContent = '当前粉丝：' + currentFollowers + ' · 已导入 ' + summary;
        document.getElementById('csvPreviewSummary').textContent = '已提交导入 ' + res.rows.length + ' 行快照';
      });

      renderTree();
      renderPending();
    </script>
  </body>
  </html>`;
}

function buildConnectSheetHtml(fixtures, mockUrls) {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="light">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar"><div style="font-weight:700;">积微 Inchwise</div></aside>
      <main class="main-stage">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <section class="sketch-card" data-card data-testid="connect-existing-accounts">
            <strong style="display:block;margin-bottom:8px;">已绑定账号</strong>
            <div id="existingAccountsList"></div>
          </section>
          <section class="sketch-card" data-card data-testid="connect-sheet">
            <div class="row-flex" style="justify-content:space-between;margin-bottom:12px;">
              <h1 style="margin:0;">统一绑定账号弹窗</h1>
              <span id="connectModeBadge" data-testid="connect-mode-badge" class="chip">create</span>
            </div>
            <div class="row-flex" style="margin-bottom:12px;">
              <label for="brandSelect">所属品牌</label>
              <select id="brandSelect" data-testid="connect-brand-select">
                <option value="示例品牌A">示例品牌A</option>
                <option value="示例品牌B">示例品牌B</option>
              </select>
              <button type="button" id="newBrandBtn" data-testid="new-brand-btn">＋ 新建品牌…</button>
              <span id="activeBrandLabel" data-testid="active-brand-label" class="muted">示例品牌A</span>
            </div>
            <div class="grid-cards" data-testid="platform-tiles">
              ${fixtures.platforms.map((p) => `
                <button type="button" class="chip" data-testid="tile-${p.id}" data-platform="${p.label}" data-mode="${p.mode}">
                  ${p.label}
                </button>
              `).join('')}
            </div>
            <div id="lookupBox" style="margin-top:12px;">
              <div class="field">
                <label for="displayNameInput">展示名称</label>
                <input id="displayNameInput" data-testid="connect-display-name-input" type="text" value="测试创作者" />
              </div>
              <div class="row-flex">
                <input id="queryInput" data-testid="connect-query-input" type="text" value="测试创作者" aria-label="账号链接或昵称" />
                <button type="button" id="lookupBtn" data-testid="connect-lookup-btn">识别账号</button>
              </div>
              <button type="button" id="wechatQrBtn" data-testid="wechat-qr-btn" hidden style="margin-top:8px;">打开视频号助手扫码…</button>
              <div id="browserOnlyHint" data-testid="browser-only-hint" class="muted" hidden style="margin-top:8px;">仅支持浏览器助手登录与手工快照</div>
            </div>
            <div id="candidateList" data-testid="connect-candidates" class="muted" style="margin-top:10px;"></div>
            <div class="row-flex" style="margin-top:12px;">
              <button type="button" id="confirmConnectBtn" class="btn-primary" data-primary="true" data-testid="connect-confirm-btn">确认绑定</button>
              <span id="connectStatus" data-testid="connect-status" class="muted">ready</span>
            </div>
          </section>
        </div>
      </main>
    </div>
    <script>
      const TIKHUB_BASE = ${JSON.stringify(mockUrls.tikhub || '')};
      let accounts = ${JSON.stringify(fixtures.workspace.accounts)};
      let selectedPlatform = 'B站';
      let sheetMode = 'create';
      let editingAccountId = null;
      const tiles = document.querySelectorAll('[data-platform]');

      function setSheetMode(mode, accountId = null) {
        sheetMode = mode;
        editingAccountId = accountId;
        document.getElementById('connectModeBadge').textContent = mode;
        document.getElementById('confirmConnectBtn').textContent = mode === 'edit' ? '保存修改' : '确认绑定';
      }

      function selectPlatformLabel(label) {
        selectedPlatform = label;
        tiles.forEach((tile) => {
          const matched = tile.dataset.platform === label;
          tile.classList.toggle('active', matched);
          if (matched) {
            const mode = tile.dataset.mode;
            document.getElementById('wechatQrBtn').hidden = selectedPlatform !== '视频号';
            document.getElementById('browserOnlyHint').hidden = mode !== 'browser-only';
            document.getElementById('lookupBtn').hidden = mode === 'browser-only';
          }
        });
      }

      function renderExistingAccounts() {
        const host = document.getElementById('existingAccountsList');
        host.innerHTML = accounts.map((a) =>
          '<div class="row-flex" data-existing-account="' + a.id + '" style="justify-content:space-between;margin-top:6px;">' +
            '<span>' + a.brand + ' · ' + a.platform + ' · <strong>' + a.displayName + '</strong> (' + a.handle + ')</span>' +
            '<button type="button" data-edit-account="' + a.id + '">编辑</button>' +
          '</div>'
        ).join('');
        host.querySelectorAll('[data-edit-account]').forEach((btn) => {
          btn.addEventListener('click', () => {
            const target = accounts.find((x) => x.id === btn.dataset.editAccount);
            if (!target) return;
            setSheetMode('edit', target.id);
            const brandSel = document.getElementById('brandSelect');
            if (!Array.from(brandSel.options).some((o) => o.value === target.brand)) {
              const opt = document.createElement('option');
              opt.value = target.brand;
              opt.textContent = target.brand;
              brandSel.appendChild(opt);
            }
            brandSel.value = target.brand;
            document.getElementById('activeBrandLabel').textContent = target.brand;
            selectPlatformLabel(target.platform);
            document.getElementById('displayNameInput').value = target.displayName;
            document.getElementById('queryInput').value = target.handle;
          });
        });
      }

      tiles.forEach((tile) => {
        tile.addEventListener('click', () => {
          selectPlatformLabel(tile.dataset.platform);
          if (sheetMode !== 'edit') setSheetMode('connect', null);
        });
      });
      document.getElementById('newBrandBtn').addEventListener('click', () => {
        const opt = document.createElement('option');
        opt.value = '新建测试品牌C';
        opt.textContent = '新建测试品牌C';
        const sel = document.getElementById('brandSelect');
        sel.appendChild(opt);
        sel.value = '新建测试品牌C';
        document.getElementById('activeBrandLabel').textContent = '新建测试品牌C';
      });
      document.getElementById('lookupBtn').addEventListener('click', async () => {
        if (sheetMode !== 'edit') setSheetMode('connect', null);
        const res = await fetch(TIKHUB_BASE + '/api/v1/bilibili/app/fetch_search_by_type?keyword=' + encodeURIComponent(document.getElementById('queryInput').value), {
          headers: { Authorization: 'Bearer tikhub_mock_placeholder_0001' }
        });
        const data = await res.json();
        const item = data?.data?.items?.[0];
        if (item) {
          document.getElementById('displayNameInput').value = item.uname;
        }
        document.getElementById('candidateList').textContent = item ? ('候选：' + item.uname + ' (粉丝 ' + item.fans + ')') : '未匹配';
      });
      document.getElementById('wechatQrBtn').addEventListener('click', () => {
        document.getElementById('connectStatus').textContent = 'wechat-qr-launched';
      });
      document.getElementById('confirmConnectBtn').addEventListener('click', () => {
        const brand = document.getElementById('brandSelect').value;
        const displayName = document.getElementById('displayNameInput').value.trim();
        const handle = document.getElementById('queryInput').value.trim();
        if (sheetMode === 'edit' && editingAccountId) {
          const target = accounts.find((x) => x.id === editingAccountId);
          if (target) {
            target.brand = brand;
            target.platform = selectedPlatform;
            target.displayName = displayName;
            target.handle = handle;
          }
          renderExistingAccounts();
          document.getElementById('connectStatus').textContent = 'updated:' + editingAccountId + ':' + displayName + ':' + handle;
          return;
        }
        const newId = 'acc_new_' + (accounts.length + 1);
        accounts.push({
          id: newId,
          brand,
          platform: selectedPlatform,
          displayName: displayName || selectedPlatform + '账号',
          handle: handle || 'mock_handle',
        });
        renderExistingAccounts();
        document.getElementById('connectStatus').textContent = 'bound:' + brand + ':' + selectedPlatform;
      });
      renderExistingAccounts();
    </script>
  </body>
  </html>`;
}

function buildSettingsHtml(fixtures, mockUrls) {
  return `<!doctype html>
  <html lang="zh-CN" data-sketch-theme="light">
  <head><meta charset="utf-8" /><style>${buildSketchbookCss()}</style></head>
  <body>
    <div id="root" class="app-shell" data-sketch-root>
      <aside class="sidebar"><div style="font-weight:700;">积微 Inchwise</div></aside>
      <main class="main-stage" data-testid="settings-page">
        <div class="page-backdrop" data-sketch-backdrop data-grid-step="24" data-dot-step="16"></div>
        <div class="content-layer">
          <h1 style="margin:0;">设置</h1>
          <div class="row-flex" role="tablist" data-testid="settings-tabs">
            ${fixtures.settings.tabs.map((tab, idx) => `
              <button type="button" role="tab" class="chip ${idx === 0 ? 'active' : ''}" data-tab-idx="${idx}" data-testid="settings-tab-${idx}">${tab}</button>
            `).join('')}
          </div>
          <section class="sketch-card" data-card data-tab-panel="0">
            <strong>通用设置</strong>
            <div class="muted" style="margin-top:6px;">每日定时刷新：09:00 · 菜单栏托盘卡片已启用</div>
          </section>
          <section class="sketch-card" data-card data-tab-panel="1" hidden>
            <strong>外观设置</strong>
            <div class="row-flex" style="margin-top:8px;">
              <button type="button" class="chip active" id="trendRedUp" data-testid="trend-red-up">涨红跌绿</button>
              <button type="button" class="chip" id="trendGreenUp" data-testid="trend-green-up">涨绿跌红</button>
            </div>
            <div id="trendSchemeLabel" data-testid="trend-scheme-label" class="muted" style="margin-top:6px;">red-up</div>
          </section>
          <section class="sketch-card" data-card data-tab-panel="2" hidden>
            <strong>账号与连接</strong>
            <div class="row-flex" style="margin-top:8px;">
              <button type="button" id="fetchBalanceBtn" class="btn-primary" data-primary="true" data-testid="fetch-monid-balance">查询 Monid 余额</button>
              <span id="balanceResult" data-testid="monid-balance-result" class="tabular-nums" data-stat>--</span>
            </div>
            <div style="margin-top:10px;" data-testid="dependency-commands">
              ${fixtures.settings.dependencies.map((d) => `
                <div class="muted">${d.label}: <code>${d.macCmd}</code> | <code>${d.winCmd}</code></div>
              `).join('')}
            </div>
          </section>
          <section class="sketch-card" data-card data-tab-panel="3" hidden>
            <strong>高级设置</strong>
            <div class="row-flex" style="margin-top:8px;">
              <button type="button" id="backupBtn" data-testid="settings-backup-btn">立即备份工作区</button>
              <button type="button" id="restoreBtn" data-testid="settings-restore-btn">从备份恢复</button>
            </div>
            <div id="advStatus" data-testid="settings-adv-status" class="muted" style="margin-top:6px;">idle</div>
          </section>
        </div>
      </main>
    </div>
    <script>
      const MONID_BASE = ${JSON.stringify(mockUrls.monid || '')};
      document.querySelectorAll('[data-tab-idx]').forEach((btn) => {
        btn.addEventListener('click', () => {
          document.querySelectorAll('[data-tab-idx]').forEach((b) => b.classList.remove('active'));
          btn.classList.add('active');
          document.querySelectorAll('[data-tab-panel]').forEach((p) => {
            p.hidden = p.dataset.tabPanel !== btn.dataset.tabIdx;
          });
        });
      });
      document.getElementById('trendGreenUp').addEventListener('click', () => {
        document.getElementById('trendSchemeLabel').textContent = 'green-up';
      });
      document.getElementById('fetchBalanceBtn').addEventListener('click', async () => {
        const res = await fetch(MONID_BASE + '/v1/wallet/balance', {
          headers: { Authorization: 'Bearer monid_mock_placeholder_0001' }
        });
        const data = await res.json();
        document.getElementById('balanceResult').textContent = '$' + Number(data.balanceUsd).toFixed(2) + ' ' + data.currency;
      });
      let backupSnapshot = null;
      document.getElementById('backupBtn').addEventListener('click', () => {
        backupSnapshot = { createdAt: '2026-11-26T09:00:00Z', accountsCount: 3 };
        document.getElementById('advStatus').textContent = 'backup-created';
      });
      document.getElementById('restoreBtn').addEventListener('click', () => {
        if (!backupSnapshot) {
          document.getElementById('advStatus').textContent = 'no-backup-available';
          return;
        }
        document.getElementById('advStatus').textContent = 'backup-restored:' + backupSnapshot.accountsCount;
      });
    </script>
  </body>
  </html>`;
}

export const cases = [
  {
    id: 'FI-12-T1-01',
    feature: 'FI-12',
    tier: 1,
    title: 'Today page: health bar, Hero total/delta, 7/30/90d & delta/total toggles, milestone, cards + peek, refresh',
    tags: ['today', 'dashboard', 'monid'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        return openDomainBPage(ctx, {
          route: '/',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          const heroText = await page.textContent('[data-testid="today-hero-total"]');
          assert.ok(heroText.includes('11.77') || heroText.includes('117,650'), `Unexpected hero total: ${heroText}`);

          await page.click('[data-testid="chart-period-30"]');
          assert.equal(await page.getAttribute('[data-testid="chart-period-30"]', 'aria-pressed'), 'true');
          await page.click('[data-testid="chart-mode-total"]');
          assert.equal(await page.getAttribute('[data-testid="chart-mode-total"]', 'aria-pressed'), 'true');
          assert.equal(await page.isVisible('[data-testid="follower-milestone"]'), true);

          await page.click('[data-testid="platform-card-B站"]');
          await page.waitForSelector('[data-testid="platform-peek-B站"]', { state: 'visible' });

          await page.click('[data-testid="today-refresh-all-btn"]');
          await page.waitForSelector('[data-testid="today-refresh-summary"]', { state: 'visible', timeout: 8000 });
          assert.ok(ctx.mocks.mocks.monid.getRunCallCount('/api/v1/bilibili/web/fetch_user_relation_stat') >= 1);
          return 'Today page real SPA widgets, toggles, peek & Monid refresh verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/',
        html: buildTodayHtml(sketchbook.workspace, ctx.mocks.baseUrls),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        assert.ok((await page.textContent('[data-testid="today-hero-total"]')).includes('117,650'));
        await page.click('[data-period="30"]');
        assert.equal(await page.getAttribute('[data-testid="today-trend-chart"]', 'data-active-period'), '30');
        await page.click('[data-testid="chart-mode-toggle"]');
        assert.equal(await page.getAttribute('[data-testid="today-trend-chart"]', 'data-active-mode'), 'total');
        await page.locator('[data-peek-btn]').first().click();
        assert.equal(await page.isVisible('[data-testid="platform-peek"]'), true);

        await page.click('[data-testid="today-refresh"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="today-refresh-status"]').textContent.includes('12450'));
        assert.equal(ctx.mocks.mocks.monid.getRunCallCount('/api/v1/bilibili/web/fetch_user_relation_stat'), 1);
        return 'Today page widgets, toggles, peek & Monid refresh verified';
      });
    },
  },
  {
    id: 'FI-12-T1-02',
    feature: 'FI-12',
    tier: 1,
    title: 'Accounts page: brand/account tree, manual 万/w/千/k entry, delete + Cmd+Z undo',
    tags: ['accounts', 'chinese-number', 'undo'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        return openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
          assert.equal(await page.isVisible('[data-testid="brand-account-tree"]'), true);
          for (const [raw, formatted] of [['1.2万', '12,000'], ['1.5w', '15,000'], ['2千', '2,000'], ['12,345', '12,345']]) {
            await page.fill('[data-testid="manual-followers-input"]', raw);
            await page.click('[data-testid="manual-submit-btn"]');
            await page.waitForFunction(
              (expected) => {
                const text = document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '';
                return text.includes(expected) || text.includes(expected.replace(/,/g, ''));
              },
              formatted,
            );
          }

          const beforeDetail = await page.textContent('[data-testid="account-detail-header"]');
          assert.ok(beforeDetail.includes('测试创作者B站'));
          await page.click('[data-testid="account-delete-btn"]');
          await page.click('[data-testid="account-confirm-delete-btn"]');
          await page.waitForSelector('[data-testid="account-undo-btn"]', { state: 'visible' });
          const afterDeletePlatforms = await page.textContent('[data-testid="brand-platforms-card"]');
          assert.equal(afterDeletePlatforms.includes('测试创作者B站'), false);

          await page.keyboard.press('Meta+z');
          await page.waitForFunction(() => document.querySelector('[data-testid="brand-platforms-card"]')?.textContent?.includes('测试创作者B站'));
          return 'Real SPA manual 万/w/千/k parser + delete & Cmd+Z undo verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/accounts',
        html: buildAccountsHtml(sketchbook.workspace),
        colorScheme: 'light',
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        for (const [raw, expected] of [['1.2万', '12000'], ['1.5w', '15000'], ['2千', '2000'], ['12,345', '12345']]) {
          await page.fill('[data-testid="manual-followers-input"]', raw);
          await page.click('[data-testid="manual-save-btn"]');
          const res = await page.textContent('[data-testid="manual-result"]');
          assert.ok(res.includes(expected), `Expected ${raw} -> ${expected}, got ${res}`);
        }
        const initialDelBtns = await page.locator('[data-del-id]').count();
        await page.locator('[data-del-id]').first().click();
        assert.equal(await page.locator('[data-del-id]').count(), initialDelBtns - 1);
        await page.keyboard.press('Meta+z');
        assert.equal(await page.locator('[data-del-id]').count(), initialDelBtns);
        return 'Manual 万/w/千/k parser + delete & Cmd+Z undo verified';
      });
    },
  },
  {
    id: 'FI-12-T1-03',
    feature: 'FI-12',
    tier: 1,
    title: 'Accounts pending snapshot review (将新增/将覆盖, Approve/Reject) & CSV import preview + commit',
    tags: ['pending-review', 'csv-import'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        return openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          const panelText = await page.textContent('[data-testid="pending-review-section"]');
          assert.ok(panelText.includes('pend_01') || panelText.includes('12,610'));
          const conflictText = await page.textContent('[data-testid="conflict-alert-pend_02"]');
          assert.ok(conflictText.includes('覆盖'), `Expected overwrite conflict warning on pend_02, got: ${conflictText}`);
          await page.click('[data-testid="approve-pending-pend_01"]');
          await page.waitForFunction(() => {
            const text = document.querySelector('[data-testid="snapshot-history-section"]')?.textContent || '';
            return text.includes('12,610') || text.includes('12610');
          });
          await page.click('[data-testid="reject-pending-pend_02"]');
          await page.waitForFunction(() => document.querySelectorAll('[data-testid^="pending-item-"]').length === 0);

          await page.click('[data-testid="accounts-open-csv-btn"]');
          await page.waitForSelector('[data-testid="csv-import-panel"]', { state: 'visible' });
          await page.fill('[data-testid="csv-textarea"]', sketchbook.workspace.csvValid);
          await page.click('[data-testid="csv-preview-btn"]');
          await page.waitForSelector('[data-testid="csv-preview-result"]', { state: 'visible' });
          await page.click('[data-testid="csv-commit-btn"]');
          await page.waitForSelector('[data-testid="csv-ok-feedback"]', { state: 'visible' });
          const historyText = await page.textContent('[data-testid="snapshot-history-section"]');
          assert.ok((historyText.includes('12,680') || historyText.includes('12680')) && historyText.includes('2026-11-26'));
          return 'Real SPA pending snapshot review & CSV import commit verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/accounts',
        html: buildAccountsHtml(sketchbook.workspace),
        colorScheme: 'light',
      }, async (page) => {
        const panelText = await page.textContent('[data-testid="pending-review-panel"]');
        assert.ok(panelText.includes('将新增') && panelText.includes('将覆盖'));
        await page.click('[data-approve="pend_01"]');
        assert.ok((await page.textContent('[data-testid="snapshot-history"]')).includes('12610'));
        await page.click('[data-reject="pend_02"]');
        assert.equal(await page.locator('[data-pending-id]').count(), 0);

        await page.click('[data-testid="open-csv-modal"]');
        await page.click('[data-testid="csv-preview-btn"]');
        assert.ok((await page.textContent('[data-testid="csv-preview-summary"]')).includes('将新增 3 行'));
        await page.click('[data-testid="csv-commit-btn"]');
        assert.ok((await page.textContent('[data-testid="csv-preview-summary"]')).includes('已提交导入 3 行'));
        const historyText = await page.textContent('[data-testid="snapshot-history"]');
        assert.ok(historyText.includes('12680') && historyText.includes('2026-11-26'), `Expected committed CSV snapshot in history, got: ${historyText}`);
        return 'Pending snapshot review & dynamic CSV import commit verified';
      });
    },
  },
  {
    id: 'FI-12-T1-04',
    feature: 'FI-12',
    tier: 1,
    title: '8-platform unified binding modal (create/connect/edit, + 新建品牌…, mock gateway lookup & confirm)',
    tags: ['connect-sheet', '8-platforms', 'brand', 'edit-mode'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true, tikhubConfigured: true });
        return openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          await page.click('[data-testid="accounts-header-create-btn"]');
          const modal = page.locator('[data-testid="account-connect-modal"]');
          await modal.waitFor({ state: 'visible' });
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });

          const tiles = page.locator('[data-testid^="platform-tile-"]');
          assert.equal(await tiles.count(), 8);
          for (const platLabel of ['B站', '小红书', '抖音', '视频号', 'YouTube', 'X', 'Instagram', 'TikTok']) {
            assert.equal(await page.isVisible(`[data-testid="platform-tile-${platLabel}"]`), true);
          }

          await modal.getByRole('button', { name: '新建品牌' }).click();
          await page.fill('[data-testid="connect-brand-input"]', '新建测试品牌C');
          await page.click('[data-testid="platform-tile-B站"]');
          await page.fill('[data-testid="connect-lookup-input"]', 'MockCreator');
          await page.click('[data-testid="connect-lookup-btn"]');
          await page.waitForSelector('[data-testid="connect-candidate-preview"]', { state: 'visible' });
          const candText = await page.textContent('[data-testid="connect-candidate-preview"]');
          assert.ok(candText.includes('12,450') || candText.includes('12450'));
          await page.click('[data-testid="connect-confirm-btn"]');
          await page.waitForFunction(() => {
            const m = document.querySelector('[data-testid="account-connect-modal"]');
            return !m || !m.hasAttribute('open');
          });
          await page.waitForFunction(() => document.querySelector('[data-testid="brand-account-tree"]')?.textContent?.includes('新建测试品牌C'));

          // Switch back to 示例品牌A -> 测试创作者B站 and test in-place edit mode
          await page.click('[data-testid="brand-tree-item-示例品牌A"]');
          await page.click('[data-testid="brand-platform-row-acc_bili_mock_01"]');
          await page.click('[data-testid="account-edit-btn"]');
          await modal.waitFor({ state: 'visible' });
          await page.fill('[data-testid="connect-display-name-input"]', '测试创作者B站_已更新');
          await page.click('[data-testid="connect-confirm-btn"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="account-detail-header"]')?.textContent?.includes('测试创作者B站_已更新'));
          return 'Real SPA 8-platform modal create/connect/edit, +新建品牌, lookup & in-place update verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/accounts',
        html: buildConnectSheetHtml(sketchbook, ctx.mocks.baseUrls),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true });
        const tilesCount = await page.locator('[data-testid="platform-tiles"] button').count();
        assert.equal(tilesCount, 8);
        for (const p of sketchbook.platforms) {
          assert.equal(await page.isVisible(`[data-testid="tile-${p.id}"]`), true);
        }

        const initialCount = await page.locator('[data-existing-account]').count();
        await page.click('[data-testid="new-brand-btn"]');
        assert.equal(await page.textContent('[data-testid="active-brand-label"]'), '新建测试品牌C');

        await page.click('[data-testid="connect-lookup-btn"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="connect-candidates"]').textContent.includes('12450'));
        assert.equal(await page.textContent('[data-testid="connect-mode-badge"]'), 'connect');
        await page.click('[data-testid="connect-confirm-btn"]');
        assert.equal(await page.textContent('[data-testid="connect-status"]'), 'bound:新建测试品牌C:B站');
        const countAfterCreate = await page.locator('[data-existing-account]').count();
        assert.equal(countAfterCreate, initialCount + 1);

        // Edit mode: edit existing account in-place without duplicate creation
        await page.locator('[data-edit-account]').first().click();
        assert.equal(await page.textContent('[data-testid="connect-mode-badge"]'), 'edit');
        assert.equal(await page.inputValue('[data-testid="connect-display-name-input"]'), '测试创作者B站');
        assert.equal(await page.inputValue('[data-testid="connect-query-input"]'), '10000001');

        await page.fill('[data-testid="connect-display-name-input"]', '测试创作者B站_已更新');
        await page.fill('[data-testid="connect-query-input"]', '10000099');
        await page.click('[data-testid="connect-confirm-btn"]');

        assert.equal(await page.locator('[data-existing-account]').count(), countAfterCreate, 'Edit mode must update in-place without duplicate creation');
        const editStatus = await page.textContent('[data-testid="connect-status"]');
        assert.ok(editStatus.startsWith('updated:') && editStatus.includes('测试创作者B站_已更新') && editStatus.includes('10000099'));
        const existingText = await page.textContent('[data-testid="connect-existing-accounts"]');
        assert.ok(existingText.includes('测试创作者B站_已更新') && existingText.includes('10000099'));
        return '8-platform modal create/connect/edit, +新建品牌, lookup & in-place update verified';
      });
    },
  },
  {
    id: 'FI-12-T1-05',
    feature: 'FI-12',
    tier: 1,
    title: '视频号 QR shortcut, browser-only X/Instagram, and Sidecar Widget HTTP read-only contract',
    tags: ['wechat-qr', 'browser-only', 'widget-http'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, { withAccounts: true });
        await openDomainBPage(ctx, {
          route: '/#/accounts',
          colorScheme: 'light',
          seed,
        }, async (page) => {
          await page.click('[data-testid="accounts-header-create-btn"]');
          await page.waitForSelector('[data-testid="account-connect-modal"][open]', { state: 'visible' });
          await page.click('[data-testid="platform-tile-视频号"]');
          assert.equal(await page.isVisible('[data-testid="open-wechat-sidecar-btn"]'), true);

          await page.click('[data-testid="platform-tile-X"]');
          assert.equal(await page.isVisible('[data-testid="non-gateway-platform-note"]'), true);
          assert.equal(await page.locator('[data-testid="connect-lookup-btn"]').count(), 0);

          await page.click('[data-testid="platform-tile-Instagram"]');
          assert.equal(await page.isVisible('[data-testid="non-gateway-platform-note"]'), true);
        });
      } else {
        await openDomainBPage(ctx, {
          route: '/#/accounts',
          html: buildConnectSheetHtml(sketchbook, ctx.mocks.baseUrls),
          colorScheme: 'light',
        }, async (page) => {
          await page.click('[data-testid="tile-wechat_channels"]');
          assert.equal(await page.isVisible('[data-testid="wechat-qr-btn"]'), true);
          await page.click('[data-testid="wechat-qr-btn"]');
          assert.equal(await page.textContent('[data-testid="connect-status"]'), 'wechat-qr-launched');

          await page.click('[data-testid="tile-x"]');
          assert.equal(await page.isVisible('[data-testid="browser-only-hint"]'), true);
          assert.equal(await page.isHidden('[data-testid="connect-lookup-btn"]'), true);

          await page.click('[data-testid="tile-instagram"]');
          assert.equal(await page.isVisible('[data-testid="browser-only-hint"]'), true);
        });
      }

      // Live Sidecar Widget HTTP contract check in sandbox
      const thumbDir = ctx.sandbox.makeTempDir('widget-thumbs');
      const token = 'widget_mock_token_domain_b_2026_safe';
      const handler = createWidgetRequestHandler({
        config: { web: { widgetToken: token, name: '积微', owner: 'MockLab' } },
        thumbCacheDir: thumbDir,
        getSummary: () => ({
          schemaVersion: 'cutloom-widget.v1',
          generatedAt: '2026-11-26T00:00:00Z',
          totalFollowers: 117650,
          brands: [{ name: '示例品牌A', followers: 110850 }],
          latestEpisode: { title: 'Sample', coverPath: '/nonexistent/local/cover.jpg' },
        }),
      });
      const srv = http.createServer(handler);
      await new Promise((r) => srv.listen(0, '127.0.0.1', r));
      try {
        const { port } = srv.address();
        const base = `http://127.0.0.1:${port}`;
        const unauth = await fetch(`${base}/api/widget?t=wrong`);
        ctx.assert.httpStatus(unauth, 401, 'widget unauth');
        const postReject = await fetch(`${base}/api/widget?t=${token}`, { method: 'POST' });
        ctx.assert.httpStatus(postReject, 405, 'widget read-only');
        const gone = await fetch(`${base}/api/widget/code?t=${token}`);
        ctx.assert.httpStatus(gone, 410, 'widget /code gone');
        const okRes = await fetch(`${base}/api/widget?t=${token}`);
        ctx.assert.httpStatus(okRes, 200, 'widget summary');
        const json = await okRes.json();
        assert.equal(json.totalFollowers, 117650);
        assert.equal(json.latestEpisode.coverPath, undefined, 'coverPath must be stripped');
        assert.equal(json.latestEpisode.hasCover, true);
      } finally {
        await new Promise((r) => srv.close(r));
      }
      return '视频号 QR, X/Instagram browser-only & Sidecar Widget HTTP contract verified';
    },
  },
  {
    id: 'FI-12-T1-06',
    feature: 'FI-12',
    tier: 1,
    title: 'Settings 4 tabs (通用, 外观 涨红跌绿/涨绿跌红, 账号与连接 live Monid balance + brew/winget, 高级 backup)',
    tags: ['settings', 'monid-balance', 'dependencies'],
    async run(ctx) {
      const { sketchbook } = loadDomainBFixtures(ctx.fixturesDir);
      if (ctx.mode === 'app') {
        const seed = buildAppSeedFromDomainBWorkspace(sketchbook, {
          withAccounts: true,
          backups: [{ fileName: 'seed-backup-1.json', sizeBytes: 4096 }],
        });
        return openDomainBPage(ctx, {
          route: '/#/settings',
          colorScheme: 'light',
          useMockBridge: true,
          seed,
        }, async (page) => {
          await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true, requireTabular: false });
          for (const key of ['general', 'appearance', 'connections', 'advanced']) {
            assert.equal(await page.isVisible(`[data-testid="settings-tab-${key}"]`), true);
          }

          await page.click('[data-testid="settings-tab-appearance"]');
          await page.click('[data-testid="delta-scheme-green-up"]');
          assert.equal(await page.getAttribute('html', 'data-delta-scheme'), 'green-up');

          await page.click('[data-testid="settings-tab-connections"]');
          await page.click('[data-testid="refresh-monid-balance-btn"]');
          await page.waitForFunction(() => document.querySelector('[data-testid="monid-balance-info"]')?.textContent?.includes('$18.75'));
          const envText = await page.textContent('[data-testid="local-environment-card"]');
          assert.ok(envText.includes('brew install yt-dlp'));

          await page.click('[data-testid="settings-tab-advanced"]');
          await page.click('[data-testid="create-backup-btn"]');
          await page.waitForSelector('[data-testid="backup-ok-feedback"]', { state: 'visible' });
          await page.locator('[data-testid^="restore-backup-btn-"]').first().click();
          await page.waitForSelector('[data-testid="restore-confirm-dialog"][open]', { state: 'visible' });
          await page.click('[data-testid="restore-confirm-btn"]');
          await page.waitForFunction(() => {
            const d = document.querySelector('[data-testid="restore-confirm-dialog"]');
            return !d || !d.hasAttribute('open');
          });
          return 'Real SPA Settings 4 tabs, Monid live $18.75 balance, brew/env & backup/restore round-trip verified';
        });
      }

      return openDomainBPage(ctx, {
        route: '/#/settings',
        html: buildSettingsHtml(sketchbook, ctx.mocks.baseUrls),
        colorScheme: 'light',
        useMockBridge: true,
      }, async (page) => {
        await auditSketchbookPage(page, { theme: 'light', checkBackdrop: true, checkOverlap: true, requireTabular: false });
        for (let i = 0; i < 4; i += 1) {
          assert.equal(await page.textContent(`[data-testid="settings-tab-${i}"]`), sketchbook.settings.tabs[i]);
        }
        await page.click('[data-testid="settings-tab-1"]');
        await page.click('[data-testid="trend-green-up"]');
        assert.equal(await page.textContent('[data-testid="trend-scheme-label"]'), 'green-up');

        await page.click('[data-testid="settings-tab-2"]');
        await page.click('[data-testid="fetch-monid-balance"]');
        await page.waitForFunction(() => document.querySelector('[data-testid="monid-balance-result"]').textContent.includes('$18.75'));
        const depsText = await page.textContent('[data-testid="dependency-commands"]');
        assert.ok(depsText.includes('brew install yt-dlp') && depsText.includes('winget install'));

        await page.click('[data-testid="settings-tab-3"]');
        await page.click('[data-testid="settings-backup-btn"]');
        assert.equal(await page.textContent('[data-testid="settings-adv-status"]'), 'backup-created');
        await page.click('[data-testid="settings-restore-btn"]');
        assert.equal(await page.textContent('[data-testid="settings-adv-status"]'), 'backup-restored:3');
        return 'Settings 4 tabs, Monid live $18.75 balance, brew/winget & backup/restore round-trip verified';
      });
    },
  },
];
