import { expect, test } from '@playwright/test';
import { installMockBridge, localCivilDay } from './helpers/mockHarness';

test.describe('E2E 03: One-click refresh & gateway://refresh-progress', () => {
  test('refreshes bound accounts, updates hero total and recent works', async ({ page }) => {
    const yesterday = localCivilDay(-1);
    await installMockBridge(page, {
      onboardingCompleted: true,
      monidKey: 'monid_live_e2e_mock_1234',
      accounts: [
        {
          id: 'acc-bili',
          brand: '积微工坊',
          platform: 'B站',
          displayName: '积微实验室',
          remoteId: '4028192',
        },
        {
          id: 'acc-xhs',
          brand: '积微工坊',
          platform: '小红书',
          displayName: '积微笔记',
          remoteId: 'xhs-8821',
        },
      ],
      snapshots: [
        { id: 's1', accountId: 'acc-bili', date: yesterday, followers: 20000 },
        { id: 's2', accountId: 'acc-xhs', date: yesterday, followers: 5000 },
      ],
    });

    await page.goto('/');
    await expect(page.getByTestId('today-hero-total')).toContainText('2.50 万');

    await page.getByTestId('today-refresh-all-btn').click();
    const progressBanner = page.getByTestId('today-refresh-progress');
    await expect(progressBanner).toBeVisible();
    await expect(progressBanner).toContainText('正在同步：');
    await expect(progressBanner).toContainText('进度');

    await expect(page.getByTestId('today-refresh-summary')).toContainText('已同步 2 个账号的最新粉丝与作品');
    await expect(page.getByTestId('today-hero-total')).toContainText('2.52 万');
    await expect(page.getByTestId('recent-works-section')).toContainText('积微实验室 最新动态');

    const events = await page.evaluate(
      () =>
        (window as unknown as {
          __INCHWISE_E2E_EVENTS__: Array<{ event: string; payload: { accountId?: string; stage?: string } }>;
        }).__INCHWISE_E2E_EVENTS__,
    );
    const progressEvents = events.filter((e) => e.event === 'gateway://refresh-progress');
    expect(progressEvents.length).toBeGreaterThanOrEqual(6);
    expect(progressEvents.some((e) => e.payload.accountId === 'acc-bili' && e.payload.stage === 'profile')).toBe(true);
    expect(progressEvents.some((e) => e.payload.accountId === 'acc-xhs' && e.payload.stage === 'done')).toBe(true);
  });
});
