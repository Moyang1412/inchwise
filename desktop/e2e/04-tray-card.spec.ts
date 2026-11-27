import { expect, test } from '@playwright/test';
import { buildDemoMultiBrandSeed, installMockBridge } from './helpers/mockHarness';

test.describe('E2E 04: Pre-warmed tray-card view (344x460)', () => {
  test.use({ viewport: { width: 344, height: 460 } });

  test('renders multi-brand filters, sparklines, no horizontal overflow, and dispatches tray commands', async ({
    page,
  }) => {
    await installMockBridge(page, buildDemoMultiBrandSeed());
    await page.goto('/tray.html');

    await expect(page.getByTestId('tray-card-root')).toBeVisible();
    await expect(page.getByTestId('tray-brand-bar')).toBeVisible();
    await expect(page.getByTestId('tray-hero-total')).toContainText('3.59 万');

    // No horizontal overflow at 344px width
    const hasOverflow = await page.evaluate(() => {
      const doc = document.documentElement;
      const rows = document.querySelector('[data-testid="tray-platform-list"]');
      const rowsOverflow = rows ? rows.scrollWidth > rows.clientWidth : false;
      return doc.scrollWidth > doc.clientWidth || rowsOverflow;
    });
    expect(hasOverflow).toBe(false);

    // Every platform row has a 72x20 Sparkline SVG
    const sparklines = page.getByTestId('tray-sparkline-svg');
    await expect(sparklines).toHaveCount(4);

    // Filter to 灵感手账 brand
    await page.getByTestId('tray-brand-filter-灵感手账').click();
    await expect(page.getByTestId('tray-hero-title')).toContainText('灵感手账 · 粉丝');
    await expect(page.getByTestId('tray-platform-row-B站')).toHaveCount(0);

    // Switch back to 全部
    await page.getByTestId('tray-brand-filter-all').click();
    await expect(page.getByTestId('tray-platform-row-B站')).toBeVisible();

    // Refresh from tray footer
    await page.getByTestId('tray-refresh-btn').click();
    await expect(page.getByTestId('tray-update-time')).toContainText('已刷新 4 个账号');

    // Click B站 row -> open_account_from_tray
    await page.getByTestId('tray-platform-row-B站').click();
    // Click "打开积微 ↗" -> show_main_window
    await page.getByTestId('tray-open-main-btn').click();

    const log = await page.evaluate(
      () =>
        (window as unknown as {
          __INCHWISE_E2E_LOG__: Array<{ cmd: string; args: Record<string, unknown> }>;
        }).__INCHWISE_E2E_LOG__,
    );

    const refreshCalls = log.filter((entry) => entry.cmd === 'refresh_all_accounts');
    const openAccountCalls = log.filter((entry) => entry.cmd === 'open_account_from_tray');
    const showMainCalls = log.filter((entry) => entry.cmd === 'show_main_window');

    expect(refreshCalls.length).toBeGreaterThanOrEqual(1);
    expect(openAccountCalls).toHaveLength(1);
    expect(openAccountCalls[0].args).toEqual({
      brand: '积微工坊',
      platform: 'B站',
      accountId: 'acc-bili-1',
    });
    expect(showMainCalls).toHaveLength(1);
  });
});
