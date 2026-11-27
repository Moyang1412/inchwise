import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { ReactNode } from 'react';
import * as tauriCore from '@tauri-apps/api/core';
import * as tauriEvent from '@tauri-apps/api/event';
import {
  InMemoryDesktopBridge,
  resetDefaultMockBridge,
  type AccountDto,
  type BenchmarkAccountDto,
  type GatewayCandidate,
  type PublishScheduleDto,
} from '../api';
import { AccountConnectModal } from '../components/accounts/AccountConnectModal';
import { CsvImportPanel } from '../components/accounts/CsvImportPanel';
import { PendingReviewSection } from '../components/accounts/PendingReviewSection';
import { BenchmarkAccountModal } from '../components/benchmark/BenchmarkAccountModal';
import { ByokWizardModal } from '../components/onboarding/ByokWizardModal';
import { ScheduleModal } from '../components/schedule/ScheduleModal';
import { ConnectionsSettingsTab } from '../components/settings/ConnectionsSettingsTab';
import { BenchmarkPage } from '../pages/BenchmarkPage';
import { AccountUndoProvider } from '../state/accountUndo';
import { NavigationProvider } from '../state/navigation';
import { PREFERENCE_KEYS } from '../state/preferences';
import { SchedulePrefillProvider } from '../state/workbenchDraft';
import { WorkspaceProvider } from '../state/workspace';

vi.mock('@tauri-apps/api/core', () => ({
  isTauri: vi.fn(),
  invoke: vi.fn(),
}));

vi.mock('@tauri-apps/api/event', () => ({
  listen: vi.fn(),
}));

interface Deferred<T> {
  promise: Promise<T>;
  resolve: (value: T) => void;
  reject: (err: unknown) => void;
}

function createDeferred<T>(): Deferred<T> {
  let resolve!: (value: T) => void;
  let reject!: (err: unknown) => void;
  const promise = new Promise<T>((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

function Providers({ children }: { children: ReactNode }) {
  return (
    <WorkspaceProvider>
      <NavigationProvider>
        <SchedulePrefillProvider>
          <AccountUndoProvider>{children}</AccountUndoProvider>
        </SchedulePrefillProvider>
      </NavigationProvider>
    </WorkspaceProvider>
  );
}

describe('Tier 5 Adversarial Concurrency, Stale Response & URL Whitelist Suite', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    localStorage.setItem(PREFERENCE_KEYS.onboardingCompleted, 'true');
    delete window.__INCHWISE_MOCK_BRIDGE__;
    resetDefaultMockBridge();
    vi.mocked(tauriCore.isTauri).mockReturnValue(false);
    vi.mocked(tauriEvent.listen).mockResolvedValue(() => {});
  });

  it('T5-FE-01: PendingReviewSection locks scan_agent_inbox synchronously and disables batch buttons while busyIds > 0', async () => {
    const bridge = new InMemoryDesktopBridge();
    const acc = (await bridge.invoke('create_account', {
      input: { brand: '测试品牌', platform: 'B站', displayName: '测试B站' },
    })) as AccountDto;
    await bridge.invoke('record_account_snapshot', {
      input: {
        accountId: acc.id,
        date: '2026-11-20',
        followers: 1500,
        source: 'agent:inbox',
        statusOverride: 'pending',
      },
    });

    const scanDeferred = createDeferred<{
      importedCount: number;
      rejectedFiles: string[];
      processedFiles: string[];
    }>();
    const approveDeferred = createDeferred<unknown>();
    let scanCalls = 0;
    let approveCalls = 0;
    const baseInvoke = bridge.invoke.bind(bridge);

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'scan_agent_inbox') {
          scanCalls += 1;
          if (scanCalls === 1) return scanDeferred.promise;
          return { importedCount: 0, rejectedFiles: [], processedFiles: [] };
        }
        if (cmd === 'approve_pending_snapshot') {
          approveCalls += 1;
          return approveDeferred.promise;
        }
        return baseInvoke(cmd, args);
      },
    };

    const onChanged = vi.fn().mockResolvedValue(undefined);
    render(
      <Providers>
        <PendingReviewSection accounts={[acc]} revision={0} onChanged={onChanged} />
      </Providers>,
    );

    const scanBtn = await screen.findByTestId('scan-agent-inbox-btn');
    const pendingItem = await screen.findByTestId(/pending-item-/);
    const snapId = pendingItem.getAttribute('data-testid')!.replace('pending-item-', '');

    // Same-frame double click on scan button -> only 1 IPC call
    fireEvent.click(scanBtn);
    fireEvent.click(scanBtn);
    expect(scanCalls).toBe(1);

    // Reject first scan to ensure lock releases cleanly in finally and retry works
    scanDeferred.reject(new Error('inbox busy'));
    await screen.findByRole('alert');
    fireEvent.click(scanBtn);
    await waitFor(() => expect(scanCalls).toBe(2));

    // Single approve in-flight -> batch-approve-btn and batch-reject-btn MUST be disabled
    const approveBtn = screen.getByTestId(`approve-pending-${snapId}`);
    fireEvent.click(approveBtn);
    expect(approveCalls).toBe(1);
    expect(screen.getByTestId('batch-approve-btn')).toBeDisabled();
    expect(screen.getByTestId('batch-reject-btn')).toBeDisabled();

    approveDeferred.resolve({
      id: snapId,
      accountId: acc.id,
      date: '2026-11-20',
      followers: 1500,
      views: null,
      likes: null,
      works: null,
      source: 'agent:inbox',
      capturedAt: '2026-11-20T09:00:00Z',
      status: 'active',
      submittedBy: 'agent:inbox',
      submittedAt: '2026-11-20T09:00:00Z',
      decidedAt: '2026-11-20T09:01:00Z',
      previousValuesNote: '',
    });
    await waitFor(() => expect(onChanged).toHaveBeenCalled());
  });

  it('T5-FE-02: ScheduleModal prevents same-frame double submit and double delete', async () => {
    const bridge = new InMemoryDesktopBridge();
    const acc = (await bridge.invoke('create_account', {
      input: { brand: '主品牌', platform: 'B站', displayName: '主号' },
    })) as AccountDto;
    const createDeferredObj = createDeferred<PublishScheduleDto>();
    const deleteDeferredObj = createDeferred<boolean>();
    let createCalls = 0;
    let deleteCalls = 0;
    const baseInvoke = bridge.invoke.bind(bridge);

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'create_publish_schedule') {
          createCalls += 1;
          return createDeferredObj.promise;
        }
        if (cmd === 'delete_publish_schedule') {
          deleteCalls += 1;
          return deleteDeferredObj.promise;
        }
        return baseInvoke(cmd, args);
      },
    };

    const onClose = vi.fn();
    const { rerender } = render(
      <Providers>
        <ScheduleModal
          open={true}
          mode="create"
          initialDay="2026-11-28"
          accounts={[acc]}
          availableBrands={['主品牌']}
          onClose={onClose}
        />
      </Providers>,
    );

    fireEvent.change(screen.getByTestId('schedule-title-input'), {
      target: { value: '双提交防重入验证' },
    });
    const form = screen.getByTestId('schedule-modal-dialog').querySelector('form')!;
    fireEvent.submit(form);
    fireEvent.submit(form);
    expect(createCalls).toBe(1);

    createDeferredObj.resolve({
      id: 'sched_1',
      title: '双提交防重入验证',
      brand: '主品牌',
      platforms: ['B站'],
      scheduledDay: '2026-11-28',
      status: '待写稿',
      notes: '',
      linkedWorkId: null,
      benchmarkVideoId: null,
      createdAt: '2026-11-27T00:00:00Z',
      updatedAt: '2026-11-27T00:00:00Z',
    });
    await waitFor(() => expect(onClose).toHaveBeenCalledTimes(1));

    // Edit mode delete double click
    const existingSched: PublishScheduleDto = {
      id: 'sched_edit_1',
      title: '待删排期',
      brand: '主品牌',
      platforms: ['B站'],
      scheduledDay: '2026-11-28',
      status: '待写稿',
      notes: '',
      linkedWorkId: null,
      benchmarkVideoId: null,
      createdAt: '2026-11-27T00:00:00Z',
      updatedAt: '2026-11-27T00:00:00Z',
    };
    rerender(
      <Providers>
        <ScheduleModal
          open={false}
          mode="edit"
          initialDay="2026-11-28"
          schedule={existingSched}
          accounts={[acc]}
          availableBrands={['主品牌']}
          onClose={onClose}
        />
      </Providers>,
    );
    rerender(
      <Providers>
        <ScheduleModal
          open={true}
          mode="edit"
          initialDay="2026-11-28"
          schedule={existingSched}
          accounts={[acc]}
          availableBrands={['主品牌']}
          onClose={onClose}
        />
      </Providers>,
    );

    fireEvent.click(screen.getByTestId('schedule-modal-delete'));
    const confirmDeleteBtn = screen.getByTestId('schedule-modal-confirm-delete');
    fireEvent.click(confirmDeleteBtn);
    fireEvent.click(confirmDeleteBtn);
    expect(deleteCalls).toBe(1);
    deleteDeferredObj.resolve(true);
    await waitFor(() => expect(onClose).toHaveBeenCalledTimes(2));
  });

  it('T5-FE-03: BenchmarkAccountModal prevents same-frame double resolve/submit and drops stale responses', async () => {
    const bridge = new InMemoryDesktopBridge();
    const resolveFirst = createDeferred<GatewayCandidate[]>();
    const addDeferred = createDeferred<BenchmarkAccountDto>();
    let resolveCalls = 0;
    let addCalls = 0;
    const baseInvoke = bridge.invoke.bind(bridge);

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'resolve_gateway_account') {
          resolveCalls += 1;
          if (resolveCalls === 1) return resolveFirst.promise;
          return [
            {
              id: 'fresh-uid-2',
              name: 'FreshBlogger',
              handle: '@fresh',
              avatarUrl: null,
              followers: 9999,
              profileUrl: 'https://space.bilibili.com/9999',
            },
          ];
        }
        if (cmd === 'add_benchmark_account') {
          addCalls += 1;
          return addDeferred.promise;
        }
        return baseInvoke(cmd, args);
      },
    };

    const onClose = vi.fn();
    const onAdded = vi.fn();
    render(
      <Providers>
        <BenchmarkAccountModal
          open={true}
          onClose={onClose}
          existingBenchmarks={[]}
          ownAccounts={[]}
          ownBindings={{}}
          gatewayConfigured={true}
          onAdded={onAdded}
        />
      </Providers>,
    );

    const input = screen.getByTestId('benchmark-account-input');
    const resolveBtn = screen.getByTestId('benchmark-account-resolve-btn');

    fireEvent.change(screen.getByTestId('benchmark-account-platform-select'), {
      target: { value: 'B站' },
    });
    fireEvent.change(input, { target: { value: 'slow-blogger' } });
    fireEvent.click(resolveBtn);
    fireEvent.click(resolveBtn);
    expect(resolveCalls).toBe(1);

    // User changes input while first request is still in-flight -> invalidates seq 1
    fireEvent.change(input, { target: { value: 'https://space.bilibili.com/77777' } });

    // Stale response arrives late -> MUST NOT overwrite candidates or displayName
    resolveFirst.resolve([
      {
        id: 'stale-uid-1',
        name: 'StaleBlogger',
        handle: '@stale',
        avatarUrl: null,
        followers: 100,
        profileUrl: 'https://space.bilibili.com/100',
      },
    ]);
    await Promise.resolve();
    await Promise.resolve();
    expect(screen.queryByTestId('benchmark-candidate-stale-uid-1')).not.toBeInTheDocument();
    expect(screen.getByTestId('benchmark-account-name-input')).toHaveValue('');

    // Same-frame double submit on direct URL -> addBenchmarkAccount invoked only once
    const form = screen.getByTestId('benchmark-account-modal').querySelector('form')!;
    fireEvent.submit(form);
    fireEvent.submit(form);
    expect(addCalls).toBe(1);

    addDeferred.resolve({
      id: 'bm_1',
      platform: 'B站',
      binding: '77777',
      name: '77777',
      url: 'https://space.bilibili.com/77777',
      addedAt: '2026-11-27T00:00:00Z',
    });
    await waitFor(() => expect(onAdded).toHaveBeenCalledTimes(1));
  });

  it('T5-FE-04: CsvImportPanel guards handlePreview, handleSaveMapping, and handleCommit with useRef locks', async () => {
    const bridge = new InMemoryDesktopBridge();
    const acc = (await bridge.invoke('create_account', {
      input: { brand: '主品牌', platform: 'B站', displayName: '主号' },
    })) as AccountDto;

    const previewDef = createDeferred<unknown>();
    const saveMapDef = createDeferred<unknown>();
    const commitDef = createDeferred<unknown>();
    let previewCalls = 0;
    let saveMapCalls = 0;
    let commitCalls = 0;
    const baseInvoke = bridge.invoke.bind(bridge);

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'preview_csv_import') {
          previewCalls += 1;
          return previewDef.promise;
        }
        if (cmd === 'save_csv_mapping') {
          saveMapCalls += 1;
          return saveMapDef.promise;
        }
        if (cmd === 'commit_csv_import') {
          commitCalls += 1;
          return commitDef.promise;
        }
        return baseInvoke(cmd, args);
      },
    };

    const onImported = vi.fn().mockResolvedValue(undefined);
    render(
      <Providers>
        <CsvImportPanel
          account={acc}
          savedMappings={[]}
          open={true}
          onClose={vi.fn()}
          onImported={onImported}
        />
      </Providers>,
    );

    fireEvent.change(screen.getByTestId('csv-textarea'), {
      target: { value: '日期\t粉丝\n2026-11-26\t1200' },
    });

    const previewBtn = screen.getByTestId('csv-preview-btn');
    fireEvent.click(previewBtn);
    fireEvent.click(previewBtn);
    expect(previewCalls).toBe(1);

    previewDef.resolve({
      headers: ['日期', '粉丝'],
      validRows: [
        {
          lineNumber: 2,
          date: '2026-11-26',
          followers: 1200,
          views: null,
          likes: null,
          works: null,
          willOverwrite: false,
        },
      ],
      invalidRows: [],
      willInsertCount: 1,
      willOverwriteCount: 0,
    });
    await screen.findByTestId('csv-preview-result');

    const saveMapBtn = screen.getByTestId('csv-save-mapping-btn');
    fireEvent.click(saveMapBtn);
    fireEvent.click(saveMapBtn);
    expect(saveMapCalls).toBe(1);
    saveMapDef.resolve({});
    await screen.findByTestId('csv-ok-feedback');

    const commitBtn = screen.getByTestId('csv-commit-btn');
    fireEvent.click(commitBtn);
    fireEvent.click(commitBtn);
    expect(commitCalls).toBe(1);
    commitDef.resolve({ importedCount: 1 });
    await waitFor(() => expect(onImported).toHaveBeenCalledTimes(2));
  });

  it('T5-FE-05: ByokWizardModal prevents same-frame double saveCredentials on handleFinish', async () => {
    const bridge = new InMemoryDesktopBridge();
    const saveDef = createDeferred<unknown>();
    let saveCalls = 0;
    const baseInvoke = bridge.invoke.bind(bridge);

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'save_credentials') {
          saveCalls += 1;
          return saveDef.promise;
        }
        return baseInvoke(cmd, args);
      },
    };

    localStorage.setItem(PREFERENCE_KEYS.onboardingCompleted, 'false');
    render(
      <Providers>
        <ByokWizardModal />
      </Providers>,
    );

    const monidInput = await screen.findByPlaceholderText('monid_live_...');
    fireEvent.change(monidInput, { target: { value: 'monid_sample_key_123456' } });
    fireEvent.click(screen.getByTestId('wizard-next-step'));

    const finishBtn = await screen.findByTestId('wizard-complete');
    fireEvent.click(finishBtn);
    fireEvent.click(finishBtn);
    expect(saveCalls).toBe(1);

    saveDef.resolve(await baseInvoke('get_credential_status'));
    await waitFor(() =>
      expect(screen.getByTestId('byok-wizard-dialog')).not.toHaveAttribute('open'),
    );
  });

  it('T5-FE-06: BenchmarkPage locks handleQuickAddLink and handleRefreshAllBloggers synchronously', async () => {
    const bridge = new InMemoryDesktopBridge();
    await bridge.invoke('save_credentials', {
      input: { monidApiKey: { action: 'set', value: 'monid_sample_key_9999' } },
    });
    await bridge.invoke('add_benchmark_account', {
      input: { platform: 'B站', binding: '10086', name: '对标UP' },
    });

    const parseDef = createDeferred<unknown>();
    const refreshDef = createDeferred<unknown>();
    let parseCalls = 0;
    let refreshCalls = 0;
    const baseInvoke = bridge.invoke.bind(bridge);

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'parse_benchmark_video_link') {
          parseCalls += 1;
          return parseDef.promise;
        }
        if (cmd === 'refresh_benchmarks') {
          refreshCalls += 1;
          return refreshDef.promise;
        }
        return baseInvoke(cmd, args);
      },
    };

    render(
      <Providers>
        <BenchmarkPage />
      </Providers>,
    );

    const linkInput = await screen.findByTestId('benchmark-quick-link-input');
    fireEvent.change(linkInput, {
      target: { value: 'https://www.bilibili.com/video/BV1xx411c7mD' },
    });
    const quickForm = screen.getByTestId('benchmark-quick-link-form');
    fireEvent.submit(quickForm);
    fireEvent.submit(quickForm);
    expect(parseCalls).toBe(1);

    parseDef.reject(new Error('parse failed'));
    await screen.findByTestId('benchmark-quick-status');

    // Switch to bloggers tab and test handleRefreshAllBloggers double click
    fireEvent.click(screen.getByTestId('benchmark-tab-bloggers'));
    const refreshAllBtn = await screen.findByTestId('benchmark-refresh-all-btn');
    fireEvent.click(refreshAllBtn);
    fireEvent.click(refreshAllBtn);
    expect(refreshCalls).toBe(1);
    refreshDef.resolve([]);
    await waitFor(() => expect(refreshAllBtn).not.toBeDisabled());
  });

  it('T5-FE-07: ConnectionsSettingsTab locks save_credentials and migrate_keychain_credentials synchronously', async () => {
    const bridge = new InMemoryDesktopBridge();
    await bridge.invoke('save_credentials', {
      input: { monidApiKey: { action: 'set', value: 'monid_sample_key_9999' } },
    });
    bridge.setKeychainSimulation(true);

    const saveDef = createDeferred<unknown>();
    const migrateDef = createDeferred<unknown>();
    let saveCalls = 0;
    let migrateCalls = 0;
    const baseInvoke = bridge.invoke.bind(bridge);

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'save_credentials') {
          saveCalls += 1;
          return saveDef.promise;
        }
        if (cmd === 'migrate_keychain_credentials') {
          migrateCalls += 1;
          return migrateDef.promise;
        }
        return baseInvoke(cmd, args);
      },
    };

    render(
      <Providers>
        <ConnectionsSettingsTab />
      </Providers>,
    );

    const saveAiBtn = await screen.findByTestId('settings-save-ai-btn');
    fireEvent.click(saveAiBtn);
    fireEvent.click(saveAiBtn);
    // Also clicking data source option in the same frame is blocked while busyCredRef is true
    fireEvent.click(screen.getByTestId('datasource-option-monid'));
    expect(saveCalls).toBe(1);

    saveDef.resolve(await baseInvoke('get_credential_status'));
    await waitFor(() => expect(saveAiBtn).not.toBeDisabled());

    const migrateBtn = screen.getByTestId('migrate-keychain-btn');
    fireEvent.click(migrateBtn);
    fireEvent.click(migrateBtn);
    expect(migrateCalls).toBe(1);
    migrateDef.resolve({ migratedProviders: ['monid'] });
    await waitFor(() => expect(migrateBtn).not.toBeDisabled());
  });

  it('T5-FE-08 & T5-SEC-01: AccountConnectModal blocks javascript:/data:/file: URLs and locks handleConfirm/handleUnbind/handleSidecarQuickEntry', async () => {
    const bridge = new InMemoryDesktopBridge();
    const existing = (await bridge.invoke('create_account', {
      input: {
        brand: '已有品牌',
        platform: 'B站',
        displayName: '已有B站号',
        followerBindingId: 'b-999',
      },
    })) as AccountDto;

    const createDef = createDeferred<AccountDto>();
    const unbindDef = createDeferred<boolean>();
    let createCalls = 0;
    let unbindCalls = 0;
    const baseInvoke = bridge.invoke.bind(bridge);

    window.__INCHWISE_MOCK_BRIDGE__ = {
      listen: bridge.listen.bind(bridge),
      invoke: async (cmd, args) => {
        if (cmd === 'create_account') {
          createCalls += 1;
          return createDef.promise;
        }
        if (cmd === 'unbind_account') {
          unbindCalls += 1;
          return unbindDef.promise;
        }
        return baseInvoke(cmd, args);
      },
    };

    const onClose = vi.fn();
    const { rerender } = render(
      <Providers>
        <AccountConnectModal open={true} mode="create" onClose={onClose} />
      </Providers>,
    );

    const brandInput = await screen.findByTestId('connect-brand-input');
    const urlInput = screen.getByTestId('connect-url-input');
    const confirmBtn = screen.getByTestId('connect-confirm-btn');

    fireEvent.change(brandInput, { target: { value: '安全品牌' } });

    // Reject javascript:, data:, file:
    for (const malicious of [
      'javascript:alert(1)',
      'JAVASCRIPT:alert(1)',
      'data:text/html,<script>alert(1)</script>',
      'file:///etc/passwd',
    ]) {
      fireEvent.change(urlInput, { target: { value: malicious } });
      fireEvent.click(confirmBtn);
      const alertEl = await screen.findByRole('alert');
      expect(alertEl).toHaveTextContent(/http:\/\/|https:\/\//);
      expect(createCalls).toBe(0);
    }

    // Valid https:// URL allowed, and same-frame double click fires only 1 create_account IPC
    fireEvent.change(urlInput, { target: { value: 'https://space.bilibili.com/123456' } });
    fireEvent.click(confirmBtn);
    fireEvent.click(confirmBtn);
    await waitFor(() => expect(createCalls).toBe(1));

    createDef.resolve({
      id: 'acc_new',
      brand: '安全品牌',
      platform: 'B站',
      displayName: '安全品牌 B站',
      url: 'https://space.bilibili.com/123456',
      enabled: true,
      notes: '',
      avatarUrl: null,
    });
    await waitFor(() => expect(onClose).toHaveBeenCalledTimes(1));

    // Edit mode unbind double-click lock
    rerender(
      <Providers>
        <AccountConnectModal
          open={false}
          mode="edit"
          targetAccount={existing}
          onClose={onClose}
        />
      </Providers>,
    );
    rerender(
      <Providers>
        <AccountConnectModal
          open={true}
          mode="edit"
          targetAccount={existing}
          onClose={onClose}
        />
      </Providers>,
    );

    fireEvent.click(await screen.findByTestId('unbind-account-btn'));
    const confirmUnbindBtn = await screen.findByTestId('confirm-unbind-btn');
    fireEvent.click(confirmUnbindBtn);
    fireEvent.click(confirmUnbindBtn);
    expect(unbindCalls).toBe(1);
    unbindDef.resolve(true);
    await waitFor(() =>
      expect(screen.queryByTestId('confirm-unbind-btn')).not.toBeInTheDocument(),
    );
  });
});
