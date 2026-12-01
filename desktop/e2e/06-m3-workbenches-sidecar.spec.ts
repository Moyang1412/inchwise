import { expect, test, type Page } from '@playwright/test';
import {
  buildM3FullWorkbenchSeed,
  E2E_TINY_WEBM_BASE64,
  installMockBridge,
  localCivilDay,
} from './helpers/mockHarness';

function attachErrorCollector(page: Page): string[] {
  const errors: string[] = [];
  page.on('pageerror', (err) => errors.push(`pageerror: ${err.message}`));
  page.on('console', (msg) => {
    if (msg.type() === 'error') {
      errors.push(`console.error: ${msg.text()}`);
    }
  });
  return errors;
}

test.describe('E2E 06: M3 Workbenches (Review / Schedule / Benchmark) & Sidecar', () => {
  test('Review workbench: search/filter, keyboard ↑/↓, median & growth chart, Range video, comments + AI fill, autosave & completion celebration', async ({
    page,
  }) => {
    const errors = attachErrorCollector(page);
    await installMockBridge(page, buildM3FullWorkbenchSeed());
    await page.goto('/');

    await page.getByTestId('nav-item-review').click();
    await expect(page.getByTestId('review-page')).toBeVisible();

    // 1. Search & platform filter + clear
    await page.getByTestId('review-search-input').fill('Shorts');
    await expect(page.getByTestId('review-row-ShtMock0001')).toBeVisible();
    await expect(page.getByTestId('review-row-BV1m3demo001')).toHaveCount(0);
    await page.getByTestId('review-search-input').fill('不存在的作品关键词');
    await page.getByTestId('review-clear-filters').click();
    await expect(page.getByTestId('review-row-BV1m3demo001')).toBeVisible();

    // 2. Select BV1m3demo001 -> verify median comparison, growth chart, Range video player, local/AI comments
    await page.getByTestId('review-row-BV1m3demo001').click();
    await expect(page.getByTestId('review-verdict-card')).toBeVisible();
    await expect(page.getByTestId('review-peer-strip')).toBeVisible();
    await expect(page.getByTestId('review-growth-section')).toBeVisible();
    await expect(page.getByTestId('review-growth-svg')).toBeVisible();
    await expect(page.getByTestId('review-growth-own-line')).toBeVisible();
    await expect(page.getByTestId('review-growth-median-line')).toBeVisible();

    const reviewVideo = page.getByTestId('review-video-player');
    await expect(reviewVideo).toBeVisible();
    await expect
      .poll(async () =>
        reviewVideo.evaluate((el: HTMLVideoElement) => ({
          readyState: el.readyState,
          duration: Number.isFinite(el.duration) ? el.duration : 0,
        })),
      )
      .toMatchObject({
        readyState: expect.any(Number),
      });
    await expect
      .poll(async () =>
        reviewVideo.evaluate((el: HTMLVideoElement) =>
          el.readyState >= 1 && Number.isFinite(el.duration) && el.duration > 0,
        ),
      )
      .toBe(true);

    // Local word-freq insights + AI comment insight + one-click fill
    await expect(page.getByTestId('review-comments-local-insights')).toBeVisible();
    await page.getByTestId('review-comments-ai-btn').click();
    await expect(page.getByTestId('review-comments-ai-card')).toBeVisible();
    await page.getByTestId('review-ai-fill-btn').click();
    await expect(page.getByTestId('review-improvements-textarea')).toHaveValue(/【AI 评论洞察】/);

    // 3. Keyboard ArrowDown / ArrowUp navigation across works (move focus out of textarea after rAF focus)
    await page.waitForTimeout(50);
    await page.getByTestId('review-verdict-headline').click();
    const beforeSelected = await page
      .locator('[data-testid^="review-row-"][data-selected="true"]')
      .getAttribute('data-testid');
    await page.keyboard.press('ArrowDown');
    const afterDown = await page
      .locator('[data-testid^="review-row-"][data-selected="true"]')
      .getAttribute('data-testid');
    expect(afterDown).not.toBe(beforeSelected);
    await page.keyboard.press('ArrowUp');
    const afterUp = await page
      .locator('[data-testid^="review-row-"][data-selected="true"]')
      .getAttribute('data-testid');
    expect(afterUp).toBe(beforeSelected);

    // 4. Select BV1m3demo002, attach local WebM via file input & import comment JSON
    await page.getByTestId('review-row-BV1m3demo002').click();
    await page.getByTestId('review-video-file-input').setInputFiles({
      name: 'demo-local.webm',
      mimeType: 'video/webm',
      buffer: Buffer.from(E2E_TINY_WEBM_BASE64, 'base64'),
    });
    await expect(page.getByTestId('review-video-player')).toBeVisible();

    const commentPayload = Array.from({ length: 6 }, (_, i) => ({
      id: `imp-${i + 1}`,
      author: `观众${i + 1}`,
      text: i % 2 === 0 ? `请问第${i + 1}段节奏怎么剪？` : `节奏很实用，干货满满 ${i + 1}`,
      likes: 20 - i,
      time: '2026-11-26 10:00',
    }));
    await page.getByTestId('review-comments-import-input').setInputFiles({
      name: 'comments.json',
      mimeType: 'application/json',
      buffer: Buffer.from(JSON.stringify({ comments: commentPayload }), 'utf8'),
    });
    await expect(page.getByTestId('review-comments-local-insights')).toBeVisible();

    expect(errors).toEqual([]);
  });

  test('Review workbench: autosave on blur & completion celebration banner on last pending work', async ({
    page,
  }) => {
    const errors = attachErrorCollector(page);
    const d1 = localCivilDay(-1);
    const d2 = localCivilDay(-2);
    await installMockBridge(page, {
      onboardingCompleted: true,
      accounts: [
        {
          id: 'acc-bili-celeb',
          brand: '积微工坊',
          platform: 'B站',
          displayName: '积微实验室',
          remoteId: '4028192',
        },
      ],
      snapshots: [{ id: 's1', accountId: 'acc-bili-celeb', date: d1, followers: 12000 }],
      followerWorks: {
        'acc-bili-celeb': [
          {
            id: 'w-done',
            title: '已复盘作品',
            publishedAt: `${d2}T10:00:00Z`,
            views: 15000,
            likes: 900,
            comments: 40,
          },
          {
            id: 'w-last',
            title: '最后一条待复盘作品',
            publishedAt: `${d1}T10:00:00Z`,
            views: 21000,
            likes: 1200,
            comments: 60,
          },
        ],
      },
      workReviews: {
        'B站:w-done': {
          localVideoPath: null,
          shortcomings: '已有复盘记录',
          improvements: '下次直接进入主题',
          updatedAt: `${d1}T09:00:00Z`,
          checklist: { step1Compare: 'done', step2Watch: 'todo', step3Notes: 'done' },
        },
      },
    });
    await page.goto('/');
    await page.getByTestId('nav-item-review').click();
    await page.getByTestId('review-row-w-last').click();
    await expect(page.getByTestId('review-previous-callout')).toBeVisible();

    await page.getByTestId('review-shortcomings-textarea').fill('开场 3 秒字幕偏小');
    await page.getByTestId('review-improvements-textarea').fill('直接给前后对比数据');
    await page.getByTestId('review-improvements-textarea').blur();

    await expect(page.getByTestId('review-save-status')).toContainText('已保存');
    await expect(page.getByTestId('review-all-complete-banner')).toBeVisible();
    expect(errors).toEqual([]);
  });

  test('Schedule workbench: month navigation, CRUD (待写稿/制作中/已排期), and ±1 day auto-reconciliation', async ({
    page,
  }) => {
    const errors = attachErrorCollector(page);
    const today = localCivilDay(0);
    const futureDay = localCivilDay(3);
    // Keep target day inside current month and outside the ±1 day reconciliation window of recent seeded works
    const sameMonthFuture =
      futureDay.slice(0, 7) === today.slice(0, 7) ? futureDay : localCivilDay(-10);

    await installMockBridge(page, buildM3FullWorkbenchSeed());
    await page.goto('/');

    await page.getByTestId('nav-item-schedule').click();
    await expect(page.getByTestId('schedule-page')).toBeVisible();

    // 1. Month navigation: prev -> today
    const initialTitle = await page.getByTestId('schedule-month-title').textContent();
    await page.getByTestId('schedule-prev-month').click();
    await expect(page.getByTestId('schedule-month-title')).not.toHaveText(initialTitle || '');
    await page.getByTestId('schedule-today-btn').click();
    await expect(page.getByTestId('schedule-month-title')).toHaveText(initialTitle || '');

    // 2. Create 待写稿 -> Edit to 制作中 -> Edit to 已排期 -> Delete
    await page.getByTestId('schedule-new-btn').click();
    await expect(page.getByTestId('schedule-modal-dialog')).toBeVisible();
    await page.getByTestId('schedule-title-input').fill('E2E 排期全流程选题');
    await page.getByTestId('schedule-day-input').fill(sameMonthFuture);
    await page.getByTestId('schedule-status-待写稿').click();
    await page.getByTestId('schedule-notes-input').fill('初稿大纲');
    await page.getByTestId('schedule-modal-submit').click();
    await expect(page.getByTestId('schedule-modal-dialog')).not.toHaveAttribute('open');

    // Select target day & verify entry created
    await page.getByTestId(`calendar-cell-${sameMonthFuture}`).click();
    const createdCard = page.locator('[data-testid^="day-scheduled-"]', {
      hasText: 'E2E 排期全流程选题',
    });
    await expect(createdCard).toBeVisible();
    const schedTestId = await createdCard.getAttribute('data-testid');
    const schedId = schedTestId!.replace('day-scheduled-', '');

    // Edit to 制作中
    await page.getByTestId(`edit-schedule-${schedId}`).click();
    await page.getByTestId('schedule-status-制作中').click();
    await page.getByTestId('schedule-modal-submit').click();
    await expect(page.getByTestId(`day-scheduled-${schedId}`)).toContainText('制作中');

    // Edit to 已排期
    await page.getByTestId(`edit-schedule-${schedId}`).click();
    await page.getByTestId('schedule-status-已排期').click();
    await page.getByTestId('schedule-modal-submit').click();
    await expect(page.getByTestId(`day-scheduled-${schedId}`)).toContainText('已排期');

    // Delete from modal
    await page.getByTestId(`edit-schedule-${schedId}`).click();
    await page.getByTestId('schedule-modal-delete').click();
    await page.getByTestId('schedule-modal-confirm-delete').click();
    await expect(page.getByTestId(`day-scheduled-${schedId}`)).toHaveCount(0);

    // 3. ±1 day auto-reconciliation:
    // Seed has B站 work BV1m3demo001 published on d1 (yesterday) and no published X works.
    // Creating a schedule on today (within ±1 day of d1) for B站 + X auto-reconciles B站 while leaving X open!
    await page.getByTestId('schedule-new-btn').click();
    await page.getByTestId('schedule-title-input').fill('跨日自动对账验证');
    await page.getByTestId('schedule-day-input').fill(today);
    for (const plat of ['B站', 'X']) {
      const btn = page.getByTestId(`schedule-platform-${plat}`);
      if ((await btn.getAttribute('aria-pressed')) !== 'true') {
        await btn.click();
      }
    }
    await page.getByTestId('schedule-modal-submit').click();

    await page.getByTestId(`calendar-cell-${today}`).click();
    const recCard = page.locator('[data-testid^="day-scheduled-"]', {
      hasText: '跨日自动对账验证',
    });
    await expect(recCard).toBeVisible();
    const recId = (await recCard.getAttribute('data-testid'))!.replace('day-scheduled-', '');
    await page.getByTestId(`edit-schedule-${recId}`).click();
    await expect(page.getByTestId('schedule-reconciled-banner')).toBeVisible();
    await expect(page.getByTestId('schedule-reconciled-banner')).toContainText('B站 已关联');

    expect(errors).toEqual([]);
  });

  test('Benchmark workbench: link paste & download, playback controls & [mm:ss] seek, 5-module AI breakdown, convert to schedule, blogger add & detail', async ({
    page,
  }) => {
    const errors = attachErrorCollector(page);
    await installMockBridge(page, buildM3FullWorkbenchSeed());
    await page.goto('/');

    await page.getByTestId('nav-item-benchmarks').click();
    await expect(page.getByTestId('benchmark-page')).toBeVisible();

    // 1. Paste new B站 link & verify download completes and player loads
    await page
      .getByTestId('benchmark-quick-link-input')
      .fill('https://www.bilibili.com/video/BV1newE2e0001');
    await page.getByTestId('benchmark-quick-add-btn').click();

    const player = page.getByTestId('benchmark-video-player');
    await expect(player).toBeVisible();
    await expect
      .poll(async () =>
        player.evaluate(
          (el: HTMLVideoElement) =>
            el.readyState >= 1 && Number.isFinite(el.duration) && el.duration > 0,
        ),
      )
      .toBe(true);

    // 2. Speed 1.5x (via dropdown), +3s seek, insert [mm:ss] timestamp & click pill to seek
    await page.getByTestId('benchmark-speed-trigger').click();
    await page.getByTestId('benchmark-speed-1.5').click();
    await expect(page.getByTestId('benchmark-speed-trigger')).toContainText('1.5×');
    await page.getByTestId('benchmark-seek-forward').click();
    await page.getByTestId('benchmark-insert-timestamp-btn').click();
    const pill = page.locator('[data-testid^="timestamp-pill-"]').first();
    await expect(pill).toBeVisible();

    await page.getByTestId('benchmark-seek-forward').click();
    await pill.click();
    const currentAfterPill = await player.evaluate((el: HTMLVideoElement) => el.currentTime);
    expect(currentAfterPill).toBeGreaterThanOrEqual(2);
    expect(currentAfterPill).toBeLessThanOrEqual(4.5);

    // 3. 5-module AI breakdown
    await page.getByTestId('study-tab-ai').click();
    await page.getByTestId('benchmark-ai-analyze-btn').click();
    await expect(page.getByTestId('benchmark-ai-breakdown-text')).toBeVisible();
    await expect(page.getByTestId('benchmark-ai-breakdown-text')).toContainText('1. 前 3 秒钩子');
    await expect(page.getByTestId('benchmark-ai-breakdown-text')).toContainText('5. 可迁移借鉴清单');

    // 4. Convert to schedule -> opens SchedulePage with ScheduleModal prefilled
    await page.getByTestId('benchmark-convert-schedule-btn').click();
    await expect(page.getByTestId('schedule-page')).toBeVisible();
    await expect(page.getByTestId('schedule-modal-dialog')).toBeVisible();
    const prefilledTitle = await page.getByTestId('schedule-title-input').inputValue();
    expect(prefilledTitle.length).toBeGreaterThan(0);
    await expect(page.getByTestId('schedule-notes-input')).toHaveValue(/参考对标：/);
    await page.keyboard.press('Escape');
    await expect(page.getByTestId('schedule-modal-dialog')).not.toHaveAttribute('open');

    // 5. Return to Benchmark -> Bloggers tab -> Add blogger & verify detail
    await page.getByTestId('nav-item-benchmarks').click();
    await page.getByTestId('benchmark-tab-bloggers').click();
    await page.getByTestId('benchmark-add-blogger-btn').click();
    await expect(page.getByTestId('benchmark-account-modal')).toBeVisible();
    await page
      .getByTestId('benchmark-account-input')
      .fill('https://space.bilibili.com/99887766');
    await expect(page.getByTestId('benchmark-direct-parsed-hint')).toBeVisible();
    await page.getByTestId('benchmark-account-submit').click();

    await page
      .locator('[data-testid^="benchmark-blogger-row-"]', { hasText: '99887766' })
      .click();
    await expect(page.getByTestId('benchmark-blogger-detail')).toBeVisible();
    await expect(page.getByTestId('blogger-stats-line')).toBeVisible();
    await expect(page.getByTestId('blogger-median-comparison')).toBeVisible();

    expect(errors).toEqual([]);
  });

  test('Accounts + Sidecar: panel toggle, doctor/collect/widget toggle without token leak, and WeChat/X/Instagram connect entries', async ({
    page,
  }) => {
    const errors = attachErrorCollector(page);
    await installMockBridge(page, buildM3FullWorkbenchSeed());
    await page.goto('/');

    await page.getByTestId('nav-item-accounts').click();
    await page.getByTestId('accounts-toggle-sidecar-btn').click();
    await expect(page.getByTestId('sidecar-guide-card')).toBeVisible();

    // Doctor, Collect, Widget Toggle
    await page.getByTestId('sidecar-doctor-btn-积微工坊').click();
    await expect(page.getByTestId('sidecar-feedback')).toContainText('已登录');

    await page.getByTestId('sidecar-collect-btn-积微工坊').click();
    await expect(page.getByTestId('sidecar-feedback')).toContainText('采集完成');

    await expect(page.getByTestId('sidecar-widget-pill')).toContainText('免 API 额度');
    await page.getByText('高级工具：iPhone 小组件与外部投递').click();
    await page.getByTestId('sidecar-widget-toggle-btn').click();
    await expect(page.getByTestId('sidecar-widget-pill')).toContainText('小组件已开启');

    // Verify raw widget token never leaks into DOM
    const bodyText = await page.evaluate(() => document.body.textContent || '');
    expect(bodyText).not.toContain('mock_secret_widget_token_abcdef1234567890');

    // Connect Modal: X, Instagram, and WeChat (under new brand since 积微工坊 already has 视频号)
    await page.getByTestId('accounts-header-create-btn').click();
    await expect(page.getByTestId('account-connect-modal')).toBeVisible();

    await page.getByTestId('platform-tile-X').click();
    await expect(page.getByTestId('open-social-sidecar-btn')).toBeVisible();

    await page.getByTestId('platform-tile-Instagram').click();
    await expect(page.getByTestId('open-social-sidecar-btn')).toBeVisible();

    await page.getByRole('button', { name: '新建品牌' }).click();
    await page.getByTestId('platform-tile-视频号').click();
    await expect(page.getByTestId('open-wechat-sidecar-btn')).toBeVisible();

    await page.keyboard.press('Escape');
    expect(errors).toEqual([]);
  });
});
