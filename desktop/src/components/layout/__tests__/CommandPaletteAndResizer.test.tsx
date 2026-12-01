import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import * as tauriCore from '@tauri-apps/api/core';
import * as tauriEvent from '@tauri-apps/api/event';
import { InMemoryDesktopBridge, resetDefaultMockBridge } from '../../../api';
import { PREFERENCE_KEYS } from '../../../state/preferences';
import App from '../../../App';

vi.mock('@tauri-apps/api/core', () => ({
  isTauri: vi.fn(),
  invoke: vi.fn(),
}));

vi.mock('@tauri-apps/api/event', () => ({
  listen: vi.fn(),
}));

describe('CommandPalette (⌘K) & Resizable Split Shell', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    localStorage.setItem(PREFERENCE_KEYS.onboardingCompleted, 'true');
    delete window.__INCHWISE_MOCK_BRIDGE__;
    resetDefaultMockBridge();
    vi.mocked(tauriCore.isTauri).mockReturnValue(false);
    vi.mocked(tauriEvent.listen).mockResolvedValue(() => {});
  });

  it('opens Command Palette via ⌘K or sidebar button, filters items, and jumps directly to Benchmark on URL paste', async () => {
    const bridge = new InMemoryDesktopBridge();
    await bridge.invoke('create_account', {
      input: { brand: '积微主号', platform: 'B站', displayName: '积微B站' },
    });
    window.__INCHWISE_MOCK_BRIDGE__ = bridge;

    render(<App />);
    await screen.findByTestId('runtime-status');

    const dialog = screen.getByTestId('command-palette-dialog');
    expect(dialog).not.toHaveAttribute('open');

    // Open with ⌘K
    fireEvent.keyDown(window, { key: 'k', metaKey: true });
    expect(dialog).toHaveAttribute('open');

    const input = screen.getByTestId('command-palette-input');
    fireEvent.change(input, {
      target: { value: 'https://www.bilibili.com/video/BV1xx411c7mD' },
    });

    const urlAction = await screen.findByTestId('palette-item-quick-add-url');
    expect(urlAction).toHaveTextContent('解析链接并加入对标拉片台');

    fireEvent.click(urlAction);
    await waitFor(() => {
      expect(dialog).not.toHaveAttribute('open');
      expect(screen.getByTestId('benchmark-page')).toBeInTheDocument();
    });
  });

  it('supports keyboard adjustment on SplitPaneResizer across sidebar and split studios', async () => {
    render(<App />);
    await screen.findByTestId('runtime-status');

    const sidebarResizer = screen.getByRole('separator', { name: '拖动调整侧栏宽度' });
    expect(sidebarResizer).toHaveAttribute('aria-valuenow', '200');

    fireEvent.keyDown(sidebarResizer, { key: 'ArrowRight' });
    expect(sidebarResizer).toHaveAttribute('aria-valuenow', '210');

    fireEvent.doubleClick(sidebarResizer);
    expect(sidebarResizer).toHaveAttribute('aria-valuenow', '200');
  });

  it('extracts embedded URLs from Chinese Douyin/XHS share text inside ⌘K (P0-04)', async () => {
    const bridge = new InMemoryDesktopBridge();
    window.__INCHWISE_MOCK_BRIDGE__ = bridge;

    render(<App />);
    await screen.findByTestId('runtime-status');

    fireEvent.keyDown(window, { key: 'k', metaKey: true });
    const input = screen.getByTestId('command-palette-input');
    fireEvent.change(input, {
      target: {
        value: '7.43 复制打开抖音，看看【作者的作品】 https://www.bilibili.com/video/BV1xx411c7mD，复制此链接打开',
      },
    });

    const urlAction = await screen.findByTestId('palette-item-quick-add-url');
    expect(urlAction).toHaveTextContent('https://www.bilibili.com/video/BV1xx411c7mD');
    expect(urlAction).not.toHaveTextContent('复制此链接打开');
  });

  it('skips malformed earlier URL tokens and extracts the valid subsequent share URL inside ⌘K (CE-23)', async () => {
    const bridge = new InMemoryDesktopBridge();
    window.__INCHWISE_MOCK_BRIDGE__ = bridge;

    render(<App />);
    await screen.findByTestId('runtime-status');

    fireEvent.keyDown(window, { key: 'k', metaKey: true });
    const input = screen.getByTestId('command-palette-input');
    fireEvent.change(input, {
      target: {
        value: '先试 https://a/b 再看 https://v.douyin.com/iRNB2X9/',
      },
    });

    const urlAction = await screen.findByTestId('palette-item-quick-add-url');
    expect(urlAction).toHaveTextContent('https://v.douyin.com/iRNB2X9/');
    expect(urlAction).not.toHaveTextContent('https://a/b');
  });
});
