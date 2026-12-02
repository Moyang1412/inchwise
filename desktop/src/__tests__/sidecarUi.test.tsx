import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import * as tauriCore from '@tauri-apps/api/core';
import * as tauriEvent from '@tauri-apps/api/event';
import {
  InMemoryDesktopBridge,
  resetDefaultMockBridge,
  type LocalEnvironmentReportDto,
} from '../api';
import {
  InMemorySidecarMock,
  resetSidecarMock,
  setSidecarMockOverride,
  sidecarCollect,
  sidecarDoctor,
  sidecarFetchComments,
  sidecarLogin,
  sidecarWidgetControl,
  sidecarWidgetStatus,
} from '../api/sidecar';
import { PREFERENCE_KEYS } from '../state/preferences';
import App from '../App';

vi.mock('@tauri-apps/api/core', () => ({
  isTauri: vi.fn(),
  invoke: vi.fn(),
}));

vi.mock('@tauri-apps/api/event', () => ({
  listen: vi.fn(),
}));

async function setupSeededBridge() {
  const bridge = new InMemoryDesktopBridge();
  await bridge.invoke('create_account', {
    input: {
      brand: '积微主号',
      platform: 'B站',
      displayName: '积微B站',
    },
  });
  return bridge;
}

describe('Sidecar API & UI integration (FI-15b)', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    localStorage.setItem(PREFERENCE_KEYS.onboardingCompleted, 'true');
    localStorage.setItem(PREFERENCE_KEYS.activeTab, JSON.stringify('accounts'));
    document.documentElement.removeAttribute('data-theme');
    document.documentElement.removeAttribute('data-delta-scheme');
    delete window.__INCHWISE_MOCK_BRIDGE__;
    resetDefaultMockBridge();
    resetSidecarMock();
    vi.mocked(tauriCore.isTauri).mockReturnValue(false);
    vi.mocked(tauriEvent.listen).mockResolvedValue(() => {});
    Object.defineProperty(navigator, 'clipboard', {
      configurable: true,
      value: {
        writeText: vi.fn().mockResolvedValue(undefined),
      },
    });
  });

  it('routes sidecar API calls to Tauri invoke when isTauri() is true and InMemorySidecarMock when false', async () => {
    // 1. Non-Tauri mode uses InMemorySidecarMock
    const mockStatus = await sidecarWidgetStatus();
    expect(mockStatus.running).toBe(false);
    expect(mockStatus.maskedToken).toBe('mock...7890');
    expect(tauriCore.invoke).not.toHaveBeenCalled();

    const mockStarted = await sidecarWidgetControl({ action: 'start' });
    expect(mockStarted.running).toBe(true);
    expect(mockStarted.installUrl).toBeNull();

    const mockUrlRes = await sidecarWidgetControl({ action: 'copyInstallUrl' });
    expect(mockUrlRes.installUrl).toContain('?t=mock_secret_widget_token_abcdef1234567890');
    expect(mockUrlRes.message).not.toContain('mock_secret_widget_token_abcdef1234567890');

    // 2. Tauri mode calls exact IPC commands
    vi.mocked(tauriCore.isTauri).mockReturnValue(true);
    vi.mocked(tauriCore.invoke).mockResolvedValue({ ok: true });

    await sidecarDoctor({ brand: '主品牌' });
    await sidecarLogin({ brand: '主品牌' });
    await sidecarCollect({ brand: '主品牌' });
    await sidecarFetchComments({ brand: '主品牌', work: 'bilibili:BV1' });
    await sidecarWidgetStatus();
    await sidecarWidgetControl({ action: 'stop' });

    expect(vi.mocked(tauriCore.invoke).mock.calls).toEqual([
      ['sidecar_doctor', { input: { brand: '主品牌' } }],
      ['sidecar_login', { input: { brand: '主品牌' } }],
      ['sidecar_collect', { input: { brand: '主品牌' } }],
      ['sidecar_fetch_comments', { input: { brand: '主品牌', work: 'bilibili:BV1' } }],
      ['sidecar_widget_status'],
      ['sidecar_widget_control', { input: { action: 'stop' } }],
    ]);
  });

  it('renders SidecarGuideCard from AccountsPage, runs brand & widget actions, keeps raw token out of DOM, and shows missing Node/Chrome guidance', async () => {
    const bridge = await setupSeededBridge();
    const baseInvoke = bridge.invoke.bind(bridge);

    const missingEnvReport: LocalEnvironmentReportDto = {
      platform: 'darwin',
      readyCount: 2,
      totalCount: 4,
      tools: [
        {
          id: 'node',
          name: 'Node.js',
          status: 'missing',
          path: null,
          version: null,
          requirement: '>= 22.5',
          hint: '未检测到 Node.js >= 22.5',
          installCommand: 'brew install node',
          packageManager: 'brew',
        },
        {
          id: 'chrome',
          name: 'Google Chrome',
          status: 'missing',
          path: null,
          version: null,
          requirement: null,
          hint: '未检测到 Google Chrome',
          installCommand: 'brew install --cask google-chrome',
          packageManager: 'brew',
        },
      ],
    };

    bridge.queueAgentInboxBatch(
      [
        {
          accountId: (await bridge.invoke('get_workspace_snapshot') as { accounts: Array<{ id: string }> }).accounts[0].id,
          date: '2026-11-26',
          followers: 5500,
          source: 'agent:sidecar',
        },
      ],
      [],
      ['drop.json'],
    );

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'check_local_environment') {
          return missingEnvReport;
        }
        return baseInvoke(cmd, args);
      },
    };

    const mockSidecar = new InMemorySidecarMock();
    const collectSpy = vi.spyOn(mockSidecar, 'collect');
    const doctorSpy = vi.spyOn(mockSidecar, 'doctor');
    const commentsSpy = vi.spyOn(mockSidecar, 'fetchComments');
    setSidecarMockOverride(mockSidecar);

    render(<App />);

    const toggleBtn = await screen.findByTestId('accounts-toggle-sidecar-btn');
    fireEvent.click(toggleBtn);

    const card = await screen.findByTestId('sidecar-guide-card');
    expect(card).toBeInTheDocument();

    // Missing Node/Chrome banner shown
    const envWarning = await screen.findByTestId('sidecar-env-warning');
    expect(envWarning).toHaveTextContent('Node.js');
    expect(envWarning).toHaveTextContent('brew install node');

    // Per-brand actions
    fireEvent.click(screen.getByTestId('sidecar-doctor-btn-积微主号'));
    await waitFor(() => expect(doctorSpy).toHaveBeenCalledWith({ brand: '积微主号', targetBrand: '积微主号' }));
    expect(await screen.findByTestId('sidecar-feedback')).toHaveTextContent('B站：已登录');

    fireEvent.click(screen.getByTestId('sidecar-collect-btn-积微主号'));
    await waitFor(() => expect(collectSpy).toHaveBeenCalledWith({ brand: '积微主号', targetBrand: '积微主号' }));

    fireEvent.click(screen.getByTestId('sidecar-comments-btn-积微主号'));
    await waitFor(() => expect(commentsSpy).toHaveBeenCalledWith({ brand: '积微主号', targetBrand: '积微主号' }));

    // Global widget start -> copyInstallUrl -> stop; raw token & masked token MUST NOT appear in main card DOM!
    fireEvent.click(screen.getByTestId('sidecar-widget-toggle-btn'));
    await waitFor(() => {
      expect(screen.getByTestId('sidecar-widget-pill')).toHaveTextContent('小组件已开启');
    });

    fireEvent.click(screen.getByTestId('sidecar-widget-copy-btn'));
    await waitFor(() => {
      expect(navigator.clipboard.writeText).toHaveBeenCalledWith(
        'http://127.0.0.1:8787/widget?t=mock_secret_widget_token_abcdef1234567890',
      );
    });
    expect(document.body.textContent).not.toContain('mock_secret_widget_token_abcdef1234567890');
    expect(screen.queryByTestId('sidecar-widget-token-mask')).not.toBeInTheDocument();

    fireEvent.click(screen.getByTestId('sidecar-widget-toggle-btn'));
    await waitFor(() => {
      expect(screen.getByTestId('sidecar-widget-pill')).toHaveTextContent('免 API 额度');
    });

    // Scan agent inbox
    fireEvent.click(screen.getByTestId('sidecar-scan-inbox-btn'));
    expect(await screen.findByTestId('sidecar-feedback')).toHaveTextContent('导入 1 条待审快照');

    // Go to settings dependency check
    fireEvent.click(screen.getByTestId('sidecar-goto-settings-btn'));
    expect(await screen.findByTestId('settings-tab-connections')).toBeInTheDocument();
  });

  it('invokes sidecarLogin with single-platform only from AccountConnectModal quick entries and handles missing Node errors cleanly', async () => {
    const bridge = await setupSeededBridge();
    window.__INCHWISE_MOCK_BRIDGE__ = bridge;

    const mockSidecar = new InMemorySidecarMock();
    const loginSpy = vi.spyOn(mockSidecar, 'login');
    setSidecarMockOverride(mockSidecar);

    render(<App />);
    await screen.findByTestId('accounts-header-create-btn');

    // 1. WeChat Channels quick entry invokes sidecarLogin with only: ['channels']
    fireEvent.click(screen.getByTestId('accounts-header-create-btn'));
    const modal = screen.getByTestId('account-connect-modal');
    fireEvent.click(screen.getByTestId('platform-tile-视频号'));
    fireEvent.click(screen.getByTestId('open-wechat-sidecar-btn'));

    await waitFor(() =>
      expect(loginSpy).toHaveBeenCalledWith({
        brand: '积微主号',
        targetBrand: '积微主号',
        only: ['channels'],
      }),
    );
    expect(await screen.findByTestId('sidecar-guide-card')).toBeInTheDocument();
    const okFeedback = await screen.findByTestId('sidecar-feedback');
    expect(okFeedback).toHaveTextContent('已在品牌「积微主号」专用 Chrome 打开 视频号 的登录页');
    expect(okFeedback).not.toHaveTextContent('已添加平台');
    expect(okFeedback).toHaveAttribute('role', 'status');
    expect(modal).not.toHaveAttribute('open');

    // 2. sidecarLogin returning { ok: false, message } renders error alert styling (role="alert"), not info
    loginSpy.mockResolvedValueOnce({
      ok: false,
      brand: '积微主号',
      message: '打开失败：未检测到 Chrome 或 Edge',
      exitCode: 1,
    });
    fireEvent.click(screen.getByTestId('accounts-header-create-btn'));
    fireEvent.click(screen.getByTestId('platform-tile-Instagram'));
    fireEvent.change(screen.getByTestId('connect-social-handle-input'), {
      target: { value: '@test_brand_ig' },
    });
    fireEvent.click(screen.getByTestId('open-social-sidecar-btn'));

    await waitFor(() =>
      expect(loginSpy).toHaveBeenCalledWith({
        brand: '积微主号',
        targetBrand: '积微主号',
        only: ['instagram'],
      }),
    );
    await waitFor(() => {
      const errFeedback = screen.getByTestId('sidecar-feedback');
      expect(errFeedback).toHaveTextContent('打开失败：未检测到 Chrome 或 Edge');
      expect(errFeedback).toHaveAttribute('role', 'alert');
      expect(errFeedback).toHaveClass('sketch-feedback--error');
    });
    expect(modal).not.toHaveAttribute('open');

    // 3. X quick entry with rejected sidecarLogin (e.g., Node missing) still passes only: ['x'], saves account & surfaces error alert
    loginSpy.mockRejectedValueOnce(new Error('没找到 Node.js >= 22.5'));
    fireEvent.click(screen.getByTestId('accounts-header-create-btn'));
    fireEvent.click(screen.getByTestId('platform-tile-X'));
    fireEvent.change(screen.getByTestId('connect-social-handle-input'), {
      target: { value: '@test_brand_x' },
    });
    fireEvent.click(screen.getByTestId('open-social-sidecar-btn'));

    await waitFor(() =>
      expect(loginSpy).toHaveBeenCalledWith({
        brand: '积微主号',
        targetBrand: '积微主号',
        only: ['x'],
      }),
    );
    await waitFor(() => {
      const errFeedback = screen.getByTestId('sidecar-feedback');
      expect(errFeedback).toHaveTextContent('没找到 Node.js >= 22.5');
      expect(errFeedback).toHaveAttribute('role', 'alert');
      expect(errFeedback).toHaveClass('sketch-feedback--error');
    });
    expect(modal).not.toHaveAttribute('open');
  });

  it('supports single-platform login buttons and whole-brand fallback in SidecarGuideCard, and reflects only in InMemorySidecarMock', async () => {
    // Direct mock contract checks
    const directMock = new InMemorySidecarMock();
    const onlyRes = await directMock.login({ brand: '积微主号', only: ['channels'] });
    expect(onlyRes.message).toContain('视频号');
    expect(onlyRes.message).not.toContain('B站');
    const emptyRes = await directMock.login({ brand: '积微主号', only: [] });
    expect(emptyRes.message).toContain('未打开登录页');
    const unknownRes = await directMock.login({ brand: '积微主号', only: ['unknown'] });
    expect(unknownRes.message).toContain('未打开登录页');

    const bridge = await setupSeededBridge();
    await bridge.invoke('create_account', {
      input: {
        brand: '积微主号',
        platform: '视频号',
        displayName: '积微视频号',
      },
    });
    window.__INCHWISE_MOCK_BRIDGE__ = bridge;

    const mockSidecar = new InMemorySidecarMock();
    const loginSpy = vi.spyOn(mockSidecar, 'login');
    setSidecarMockOverride(mockSidecar);

    render(<App />);
    fireEvent.click(await screen.findByTestId('accounts-toggle-sidecar-btn'));
    await screen.findByTestId('sidecar-guide-card');

    // 1. Clicking single-platform 视频号 button passes only: ['channels']
    fireEvent.click(screen.getByTestId('sidecar-login-platform-btn-积微主号-channels'));
    await waitFor(() =>
      expect(loginSpy).toHaveBeenCalledWith({
        brand: '积微主号',
        targetBrand: '积微主号',
        only: ['channels'],
      }),
    );
    expect(await screen.findByTestId('sidecar-feedback')).toHaveTextContent(
      '已在品牌「积微主号」专用 Chrome 打开 视频号 的登录页',
    );

    // 2. Clicking single-platform B站 button passes only: ['bilibili']
    fireEvent.click(screen.getByTestId('sidecar-login-platform-btn-积微主号-bilibili'));
    await waitFor(() =>
      expect(loginSpy).toHaveBeenCalledWith({
        brand: '积微主号',
        targetBrand: '积微主号',
        only: ['bilibili'],
      }),
    );
    expect(await screen.findByTestId('sidecar-feedback')).toHaveTextContent(
      '已在品牌「积微主号」专用 Chrome 打开 B站 的登录页',
    );

    // 3. Whole-brand fallback button opens all platforms (no `only` field)
    fireEvent.click(screen.getByTestId('sidecar-login-btn-积微主号'));
    await waitFor(() =>
      expect(loginSpy).toHaveBeenCalledWith({
        brand: '积微主号',
        targetBrand: '积微主号',
      }),
    );
    expect(await screen.findByTestId('sidecar-feedback')).toHaveTextContent(
      '已在品牌「积微主号」专用 Chrome 打开已添加平台的登录页',
    );
  });

  it('clears stale sidecarFeedback when SidecarGuideCard is dismissed and re-opened via header toggle', async () => {
    const bridge = await setupSeededBridge();
    window.__INCHWISE_MOCK_BRIDGE__ = bridge;

    const mockSidecar = new InMemorySidecarMock();
    const loginSpy = vi.spyOn(mockSidecar, 'login').mockResolvedValueOnce({
      ok: false,
      brand: '积微主号',
      message: '打开失败：stale modal error',
      exitCode: 1,
    });
    setSidecarMockOverride(mockSidecar);

    render(<App />);
    await screen.findByTestId('accounts-header-create-btn');

    // Trigger modal sidecar login failure so SidecarGuideCard opens with initialFeedback
    fireEvent.click(screen.getByTestId('accounts-header-create-btn'));
    fireEvent.click(screen.getByTestId('platform-tile-视频号'));
    fireEvent.click(screen.getByTestId('open-wechat-sidecar-btn'));

    await waitFor(() => expect(loginSpy).toHaveBeenCalledTimes(1));
    const errFeedback = await screen.findByTestId('sidecar-feedback');
    expect(errFeedback).toHaveTextContent('打开失败：stale modal error');

    // Dismiss SidecarGuideCard
    const card = screen.getByTestId('sidecar-guide-card');
    fireEvent.click(screen.getByRole('button', { name: '收起' }));
    await waitFor(() => {
      expect(card).not.toBeInTheDocument();
    });

    // Re-open via header toggle button: stale feedback must be cleared
    fireEvent.click(screen.getByTestId('accounts-toggle-sidecar-btn'));
    expect(await screen.findByTestId('sidecar-guide-card')).toBeInTheDocument();
    await waitFor(() => {
      expect(screen.queryByTestId('sidecar-feedback')).not.toBeInTheDocument();
    });
  });
});
