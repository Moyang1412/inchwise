import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import * as tauriCore from '@tauri-apps/api/core';
import { resetDefaultMockBridge } from '../../../api';
import { NavigationProvider, useNavigation } from '../../../state/navigation';
import {
  PREFERENCE_KEYS,
  readUiPreferences,
} from '../../../state/preferences';
import { WorkspaceProvider } from '../../../state/workspace';
import { KeySetupPrompt } from '../../sketchbook';
import { ByokWizardModal } from '../ByokWizardModal';

vi.mock('@tauri-apps/api/core', () => ({
  isTauri: vi.fn(),
  invoke: vi.fn(),
}));

function WizardHarness({ initialStep = 1 }: { initialStep?: 1 | 2 }) {
  const { openSetupWizard, isSetupWizardOpen } = useNavigation();
  return (
    <div>
      <button type="button" onClick={() => openSetupWizard(initialStep)}>
        打开向导
      </button>
      <KeySetupPrompt kind={initialStep === 2 ? 'ai' : 'gateway'} />
      <span data-testid="wizard-open-state">{isSetupWizardOpen ? 'open' : 'closed'}</span>
      <ByokWizardModal />
    </div>
  );
}

describe('2-step BYOK onboarding wizard (FI-11c)', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    vi.mocked(tauriCore.isTauri).mockReturnValue(false);
    delete window.__INCHWISE_MOCK_BRIDGE__;
    resetDefaultMockBridge();
  });

  it('compares Monid/TikHub/Skip options, opens external links safely, and makes zero network/save calls when skipping keys', async () => {
    const invokeSpy = vi.fn(async (cmd: string) => {
      if (cmd === 'get_workspace_snapshot') {
        const { InMemoryDesktopBridge } = await import('../../../api/mockBridge');
        return new InMemoryDesktopBridge().buildWorkspaceSnapshot();
      }
      if (cmd === 'get_safe_data_dir') {
        return { rootDir: '/mock', backupsDir: '/mock/backups', isIsolatedRoot: true };
      }
      throw new Error(`Unexpected command: ${cmd}`);
    });
    const openExternalSpy = vi.fn();

    window.__INCHWISE_MOCK_BRIDGE__ = {
      invoke: invokeSpy,
      listen: vi.fn().mockResolvedValue(() => {}),
      openExternalUrl: openExternalSpy,
    };

    render(
      <WorkspaceProvider>
        <NavigationProvider>
          <WizardHarness />
        </NavigationProvider>
      </WorkspaceProvider>,
    );

    fireEvent.click(screen.getByRole('button', { name: '打开向导' }));

    const dialog = screen.getByTestId('byok-wizard-dialog');
    expect(dialog).toHaveAttribute('open');
    expect(screen.getByText(/约 \$0\.002\/次/)).toBeInTheDocument();
    expect(screen.getByText(/https:\/\/monid\.ai/)).toBeInTheDocument();
    expect(screen.getByText(/https:\/\/api\.tikhub\.io/)).toBeInTheDocument();

    fireEvent.click(screen.getByTestId('open-monid-url'));
    expect(openExternalSpy).toHaveBeenCalledWith('https://monid.ai/');

    fireEvent.click(screen.getByTestId('open-tikhub-url'));
    expect(openExternalSpy).toHaveBeenCalledWith('https://api.tikhub.io/');

    fireEvent.click(screen.getByTestId('gateway-option-none'));
    fireEvent.click(screen.getByTestId('wizard-skip-gateway-finish'));

    await waitFor(() => {
      expect(screen.getByTestId('wizard-open-state')).toHaveTextContent('closed');
    });

    expect(localStorage.getItem(PREFERENCE_KEYS.onboardingCompleted)).toBe('true');
    expect(readUiPreferences().onboardingCompleted).toBe(true);
    expect(invokeSpy).not.toHaveBeenCalledWith('test_gateway_connection', expect.anything());
    expect(invokeSpy).not.toHaveBeenCalledWith('test_ai_connection', expect.anything());
    expect(invokeSpy).not.toHaveBeenCalledWith('save_credentials', expect.anything());
  });

  it('strips Bearer prefix, discards stale concurrent test responses, and redacts plaintext secret from error messages', async () => {
    let resolveFirst!: (val: unknown) => void;
    let testCalls = 0;

    const { InMemoryDesktopBridge } = await import('../../../api/mockBridge');
    const baseBridge = new InMemoryDesktopBridge();

    window.__INCHWISE_MOCK_BRIDGE__ = {
      invoke: async (cmd, args) => {
        if (cmd === 'test_gateway_connection') {
          testCalls += 1;
          if (testCalls === 1) {
            return new Promise((resolve) => {
              resolveFirst = resolve;
            });
          }
          if (testCalls === 2) {
            return {
              source: 'monid',
              ok: true,
              balanceUsd: 88.5,
              heldUsd: 0,
              freeCreditUsd: 0,
              currency: 'USD',
              accountLabel: 'Latest',
              topupUrl: 'https://monid.ai',
              monthlyQuotaUsed: null,
              monthlyQuotaLimit: null,
              summary: '最新连接成功',
            };
          }
          throw new Error('401 Unauthorized for token monid_live_mock_placeholder_0001');
        }
        return baseBridge.invoke(cmd, args);
      },
      listen: baseBridge.listen.bind(baseBridge),
    };

    render(
      <WorkspaceProvider>
        <NavigationProvider>
          <WizardHarness />
        </NavigationProvider>
      </WorkspaceProvider>,
    );

    fireEvent.click(screen.getByTestId('goto-configure-key'));

    const input = screen.getByLabelText('Monid API Key');
    fireEvent.change(input, { target: { value: '  Bearer monid_live_mock_placeholder_0001  ' } });

    const testBtn = screen.getByTestId('test-gateway-btn');
    fireEvent.click(testBtn); // Call 1 (in flight)
    fireEvent.click(testBtn); // Call 2 (latest)

    const feedback = await screen.findByTestId('gateway-test-feedback');
    expect(feedback).toHaveTextContent('最新连接成功');
    expect(feedback).toHaveTextContent('$88.50');

    // Late resolution from Call 1 must be ignored
    resolveFirst({
      source: 'monid',
      ok: true,
      balanceUsd: 1.0,
      heldUsd: 0,
      freeCreditUsd: 0,
      currency: 'USD',
      accountLabel: 'Stale',
      topupUrl: null,
      monthlyQuotaUsed: null,
      monthlyQuotaLimit: null,
      summary: '过期响应不应覆盖',
    });
    await Promise.resolve();
    expect(screen.getByTestId('gateway-test-feedback')).not.toHaveTextContent('过期响应不应覆盖');

    // Call 3 fails with error echoing secret -> must redact plaintext secret from DOM
    fireEvent.click(testBtn);
    await waitFor(() => {
      expect(screen.getByTestId('gateway-test-feedback')).toHaveTextContent('[已脱敏密钥]');
    });
    expect(screen.getByTestId('gateway-test-feedback').textContent).not.toContain(
      'monid_live_mock_placeholder_0001',
    );
  });

  it('preserves Step 1 state when navigating back from Step 2 and submits save_credentials strictly incrementally', async () => {
    const savedPayloads: unknown[] = [];
    const { InMemoryDesktopBridge } = await import('../../../api/mockBridge');
    const baseBridge = new InMemoryDesktopBridge();

    window.__INCHWISE_MOCK_BRIDGE__ = {
      invoke: async (cmd, args) => {
        if (cmd === 'save_credentials') {
          savedPayloads.push(args);
        }
        return baseBridge.invoke(cmd, args);
      },
      listen: baseBridge.listen.bind(baseBridge),
    };

    render(
      <WorkspaceProvider>
        <NavigationProvider>
          <WizardHarness />
        </NavigationProvider>
      </WorkspaceProvider>,
    );

    // Wait for initial snapshot so credentialsStatus is loaded
    await waitFor(() => {
      expect(screen.getByTestId('goto-configure-key')).toBeInTheDocument();
    });

    fireEvent.click(screen.getByTestId('goto-configure-key'));
    fireEvent.click(screen.getByTestId('gateway-option-tikhub'));
    fireEvent.change(screen.getByLabelText('TikHub API Key'), {
      target: { value: 'Bearer tk_demo_key_999' },
    });

    // Go to Step 2 and back to Step 1
    fireEvent.click(screen.getByTestId('wizard-next-step'));
    expect(screen.getByLabelText('Base URL')).toBeInTheDocument();

    fireEvent.click(screen.getByTestId('wizard-prev-step'));
    expect(screen.getByTestId('gateway-option-tikhub')).toHaveAttribute(
      'data-selected',
      'true',
    );
    expect(screen.getByLabelText('TikHub API Key')).toHaveValue('Bearer tk_demo_key_999');

    // Go back to Step 2, skip AI -> should save ONLY tikhubApiKey & dataSource, never send remove
    fireEvent.click(screen.getByTestId('wizard-next-step'));
    fireEvent.click(screen.getByTestId('wizard-skip-ai'));

    await waitFor(() => {
      expect(screen.getByTestId('wizard-open-state')).toHaveTextContent('closed');
    });

    expect(savedPayloads).toHaveLength(1);
    expect(savedPayloads[0]).toEqual({
      input: {
        tikhubApiKey: { action: 'set', value: 'tk_demo_key_999' },
        dataSource: 'tikHub',
        preferLocalFile: true,
      },
    });
  });

  it('can test and save Step 2 OpenAI-Compatible AI configuration incrementally', async () => {
    const savedPayloads: unknown[] = [];
    const { InMemoryDesktopBridge } = await import('../../../api/mockBridge');
    const baseBridge = new InMemoryDesktopBridge();

    window.__INCHWISE_MOCK_BRIDGE__ = {
      invoke: async (cmd, args) => {
        if (cmd === 'save_credentials') {
          savedPayloads.push(args);
        }
        return baseBridge.invoke(cmd, args);
      },
      listen: baseBridge.listen.bind(baseBridge),
    };

    render(
      <WorkspaceProvider>
        <NavigationProvider>
          <WizardHarness initialStep={2} />
        </NavigationProvider>
      </WorkspaceProvider>,
    );

    await waitFor(() => {
      expect(screen.getByTestId('goto-configure-key')).toBeInTheDocument();
    });

    fireEvent.click(screen.getByTestId('goto-configure-key'));
    fireEvent.click(screen.getByTestId('ai-preset-openai'));
    fireEvent.change(screen.getByLabelText('Base URL'), {
      target: { value: 'http://localhost:11434/v1' },
    });
    fireEvent.change(screen.getByLabelText('模型名称（Model）'), {
      target: { value: 'qwen2.5:14b' },
    });
    fireEvent.change(screen.getByLabelText('API Key'), {
      target: { value: 'Bearer sk-local-123' },
    });

    fireEvent.click(screen.getByTestId('test-ai-btn'));
    expect(await screen.findByTestId('ai-test-feedback')).toHaveTextContent(
      'qwen2.5:14b',
    );

    fireEvent.click(screen.getByTestId('wizard-complete'));
    await waitFor(() => {
      expect(screen.getByTestId('wizard-open-state')).toHaveTextContent('closed');
    });

    expect(savedPayloads[0]).toEqual({
      input: {
        aiApiKey: { action: 'set', value: 'sk-local-123' },
        aiBaseUrl: { action: 'set', value: 'http://localhost:11434/v1' },
        aiModel: { action: 'set', value: 'qwen2.5:14b' },
        preferLocalFile: true,
      },
    });
  });

  it('clears cancelled/saved draft secrets on close/reopen so later Step 2 AI save never leaks or overwrites gateway dataSource', async () => {
    const savedPayloads: unknown[] = [];
    const { InMemoryDesktopBridge } = await import('../../../api/mockBridge');
    const baseBridge = new InMemoryDesktopBridge();

    window.__INCHWISE_MOCK_BRIDGE__ = {
      invoke: async (cmd, args) => {
        if (cmd === 'save_credentials') {
          savedPayloads.push(args);
        }
        return baseBridge.invoke(cmd, args);
      },
      listen: baseBridge.listen.bind(baseBridge),
    };

    function DualStepHarness() {
      const { openSetupWizard, isSetupWizardOpen } = useNavigation();
      return (
        <div>
          <button type="button" onClick={() => openSetupWizard(1)} data-testid="open-step-1">
            打开 Step 1
          </button>
          <button type="button" onClick={() => openSetupWizard(2)} data-testid="open-step-2">
            打开 Step 2
          </button>
          <span data-testid="wizard-open-state">{isSetupWizardOpen ? 'open' : 'closed'}</span>
          <ByokWizardModal />
        </div>
      );
    }

    render(
      <WorkspaceProvider>
        <NavigationProvider>
          <DualStepHarness />
        </NavigationProvider>
      </WorkspaceProvider>,
    );

    await waitFor(() => {
      expect(screen.getByTestId('open-step-1')).toBeInTheDocument();
    });

    // Session 1: type a Monid secret in Step 1, then cancel with "稍后再说"
    fireEvent.click(screen.getByTestId('open-step-1'));
    fireEvent.change(screen.getByLabelText('Monid API Key'), {
      target: { value: 'monid_live_mock_placeholder_0999' },
    });
    fireEvent.click(screen.getByRole('button', { name: '稍后再说' }));

    await waitFor(() => {
      expect(screen.getByTestId('wizard-open-state')).toHaveTextContent('closed');
    });

    // Session 2: open Step 2, enter only AI Key and complete
    fireEvent.click(screen.getByTestId('open-step-2'));
    expect(screen.getByLabelText('API Key')).toHaveValue('');
    fireEvent.change(screen.getByLabelText('API Key'), {
      target: { value: 'sk-valid-ai-only' },
    });

    // Check Step 1 input was cleared when navigating back inside Session 2
    fireEvent.click(screen.getByTestId('wizard-prev-step'));
    expect(screen.getByLabelText('Monid API Key')).toHaveValue('');
    fireEvent.click(screen.getByTestId('wizard-next-step'));

    fireEvent.click(screen.getByTestId('wizard-complete'));
    await waitFor(() => {
      expect(screen.getByTestId('wizard-open-state')).toHaveTextContent('closed');
    });

    expect(savedPayloads).toHaveLength(1);
    const payload = savedPayloads[0] as { input: Record<string, unknown> };
    expect(payload.input).toEqual({
      aiApiKey: { action: 'set', value: 'sk-valid-ai-only' },
      preferLocalFile: true,
    });
    expect(payload.input).not.toHaveProperty('monidApiKey');
    expect(payload.input).not.toHaveProperty('dataSource');

    // Session 3: reopening Step 2 has empty AI Key input
    fireEvent.click(screen.getByTestId('open-step-2'));
    expect(screen.getByLabelText('API Key')).toHaveValue('');
  });

  it('clears saved Step 1 gateway secret after completion so later Step 2 AI-only save does not re-submit gateway key or overwrite dataSource', async () => {
    const savedPayloads: unknown[] = [];
    const { InMemoryDesktopBridge } = await import('../../../api/mockBridge');
    const baseBridge = new InMemoryDesktopBridge();

    window.__INCHWISE_MOCK_BRIDGE__ = {
      invoke: async (cmd, args) => {
        if (cmd === 'save_credentials') {
          savedPayloads.push(args);
        }
        return baseBridge.invoke(cmd, args);
      },
      listen: baseBridge.listen.bind(baseBridge),
    };

    function DualStepHarness() {
      const { openSetupWizard, isSetupWizardOpen } = useNavigation();
      return (
        <div>
          <button type="button" onClick={() => openSetupWizard(1)} data-testid="open-step-1">
            打开 Step 1
          </button>
          <button type="button" onClick={() => openSetupWizard(2)} data-testid="open-step-2">
            打开 Step 2
          </button>
          <span data-testid="wizard-open-state">{isSetupWizardOpen ? 'open' : 'closed'}</span>
          <ByokWizardModal />
        </div>
      );
    }

    render(
      <WorkspaceProvider>
        <NavigationProvider>
          <DualStepHarness />
        </NavigationProvider>
      </WorkspaceProvider>,
    );

    await waitFor(() => {
      expect(screen.getByTestId('open-step-1')).toBeInTheDocument();
    });

    // Session 1: configure Monid and finish via skip-AI
    fireEvent.click(screen.getByTestId('open-step-1'));
    fireEvent.change(screen.getByLabelText('Monid API Key'), {
      target: { value: 'monid_live_mock_placeholder_0111' },
    });
    fireEvent.click(screen.getByTestId('wizard-next-step'));
    fireEvent.click(screen.getByTestId('wizard-skip-ai'));

    await waitFor(() => {
      expect(screen.getByTestId('wizard-open-state')).toHaveTextContent('closed');
    });

    // Session 2: open Step 2 from KeySetupPrompt(kind="ai"), configure only AI
    fireEvent.click(screen.getByTestId('open-step-2'));
    fireEvent.change(screen.getByLabelText('API Key'), {
      target: { value: 'sk-followup-ai-only' },
    });
    fireEvent.click(screen.getByTestId('wizard-complete'));

    await waitFor(() => {
      expect(screen.getByTestId('wizard-open-state')).toHaveTextContent('closed');
    });

    expect(savedPayloads).toHaveLength(2);
    const secondPayload = savedPayloads[1] as { input: Record<string, unknown> };
    expect(secondPayload.input).toEqual({
      aiApiKey: { action: 'set', value: 'sk-followup-ai-only' },
      preferLocalFile: true,
    });
    expect(secondPayload.input).not.toHaveProperty('monidApiKey');
    expect(secondPayload.input).not.toHaveProperty('dataSource');
  });

  it('preserves active Step 2 edits when workspace://state-updated refreshes credentialsStatus in the background', async () => {
    const { InMemoryDesktopBridge } = await import('../../../api/mockBridge');
    const baseBridge = new InMemoryDesktopBridge();
    let getSnapshotCalls = 0;

    window.__INCHWISE_MOCK_BRIDGE__ = {
      invoke: async (cmd, args) => {
        if (cmd === 'get_workspace_snapshot') {
          getSnapshotCalls += 1;
          const snap = await baseBridge.invoke(cmd, args);
          return {
            ...(snap as Record<string, unknown>),
            revision: getSnapshotCalls,
          };
        }
        return baseBridge.invoke(cmd, args);
      },
      listen: baseBridge.listen.bind(baseBridge),
    };

    render(
      <WorkspaceProvider>
        <NavigationProvider>
          <WizardHarness initialStep={1} />
        </NavigationProvider>
      </WorkspaceProvider>,
    );

    await waitFor(() => {
      expect(getSnapshotCalls).toBeGreaterThanOrEqual(1);
    });

    fireEvent.click(screen.getByRole('button', { name: '打开向导' }));
    fireEvent.click(screen.getByTestId('wizard-next-step'));

    const baseUrlInput = screen.getByLabelText('Base URL');
    fireEvent.change(baseUrlInput, {
      target: { value: 'https://custom-ai.example.com/v1' },
    });

    // Simulate background workspace://state-updated event refreshing snapshot & credentialsStatus
    await act(async () => {
      baseBridge.emit('workspace://state-updated', {
        reason: 'background-refresh',
        revision: 99,
      });
    });

    await waitFor(() => {
      expect(getSnapshotCalls).toBeGreaterThanOrEqual(2);
    });

    // Must still be on Step 2 with the edited Base URL preserved
    expect(screen.getByLabelText('Base URL')).toHaveValue(
      'https://custom-ai.example.com/v1',
    );
  });

  it('invalidates in-flight connectivity tests when switching gateway radio options or AI presets', async () => {
    let resolveMonidTest!: (val: unknown) => void;
    let resolveDeepSeekTest!: (val: unknown) => void;
    const { InMemoryDesktopBridge } = await import('../../../api/mockBridge');
    const baseBridge = new InMemoryDesktopBridge();

    window.__INCHWISE_MOCK_BRIDGE__ = {
      invoke: async (cmd, args) => {
        if (cmd === 'test_gateway_connection') {
          return new Promise((resolve) => {
            resolveMonidTest = resolve;
          });
        }
        if (cmd === 'test_ai_connection') {
          return new Promise((resolve) => {
            resolveDeepSeekTest = resolve;
          });
        }
        return baseBridge.invoke(cmd, args);
      },
      listen: baseBridge.listen.bind(baseBridge),
    };

    render(
      <WorkspaceProvider>
        <NavigationProvider>
          <WizardHarness initialStep={1} />
        </NavigationProvider>
      </WorkspaceProvider>,
    );

    await waitFor(() => {
      expect(screen.getByTestId('goto-configure-key')).toBeInTheDocument();
    });

    fireEvent.click(screen.getByRole('button', { name: '打开向导' }));

    // GatewayStep: start Monid test, switch to TikHub while in flight, then resolve Monid
    fireEvent.change(screen.getByLabelText('Monid API Key'), {
      target: { value: 'monid_live_mock_placeholder_0002' },
    });
    fireEvent.click(screen.getByTestId('test-gateway-btn'));
    expect(screen.getByTestId('test-gateway-btn')).toHaveTextContent('测试中…');

    fireEvent.click(screen.getByTestId('gateway-option-tikhub'));
    expect(screen.getByTestId('test-gateway-btn')).toHaveTextContent('测试连接');

    await act(async () => {
      resolveMonidTest({
        source: 'monid',
        ok: true,
        balanceUsd: 99.0,
        heldUsd: 0,
        freeCreditUsd: 0,
        currency: 'USD',
        accountLabel: 'Monid',
        topupUrl: null,
        monthlyQuotaUsed: null,
        monthlyQuotaLimit: null,
        summary: 'Monid 连通正常',
      });
      await Promise.resolve();
    });

    expect(screen.queryByTestId('gateway-test-feedback')).not.toBeInTheDocument();

    // AiStep: start DeepSeek test, switch preset to OpenAI-Compatible, then resolve DeepSeek
    fireEvent.click(screen.getByTestId('wizard-next-step'));
    fireEvent.change(screen.getByLabelText('API Key'), {
      target: { value: 'sk-deepseek-inflight' },
    });
    fireEvent.click(screen.getByTestId('test-ai-btn'));
    expect(screen.getByTestId('test-ai-btn')).toHaveTextContent('测试中…');

    fireEvent.click(screen.getByTestId('ai-preset-openai'));
    expect(screen.getByTestId('test-ai-btn')).toHaveTextContent('测试连接');

    await act(async () => {
      resolveDeepSeekTest({
        ok: true,
        message: 'DeepSeek 迟到响应不应显示',
      });
      await Promise.resolve();
    });

    expect(screen.queryByTestId('ai-test-feedback')).not.toBeInTheDocument();
  });
});
