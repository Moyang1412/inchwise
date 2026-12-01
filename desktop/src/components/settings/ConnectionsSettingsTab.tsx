import { useEffect, useId, useRef, useState } from 'react';
import {
  checkLocalEnvironment,
  getMonidWalletBalance,
  getTikHubMonthlyUsage,
  migrateKeychainCredentials,
  openExternalUrl,
  saveCredentials,
  testAiConnection,
  testGatewayConnection,
  type ConnectivityStatus,
  type CredentialSource,
  type DataSourcePreference,
  type LocalEnvironmentReportDto,
  type TikHubBudgetUsageDto,
} from '../../api';
import { useNavigation } from '../../state/navigation';
import { useWorkspace } from '../../state/workspace';
import { DEFAULT_AI_MODEL, DEFAULT_DEEPSEEK_BASE_URL } from '../onboarding/AiStep';
import { redactSecretFromMessage, stripBearerPrefix } from '../onboarding/GatewayStep';
import {
  KeySetupPrompt,
  SketchButton,
  SketchCard,
  TabularNumber,
} from '../sketchbook';

const SOURCE_LABELS: Record<CredentialSource, string> = {
  environment: '环境变量',
  localFile: '本机安全存储',
  keychain: '系统钥匙串',
  unconfigured: '未配置',
  keychainUnreadable: '钥匙串不可读',
  isolated: '独立工作区',
};

export function ConnectionsSettingsTab() {
  const { snapshot, refreshSnapshot } = useWorkspace();
  const { openSetupWizard } = useNavigation();

  const creds = snapshot?.credentialsStatus;

  const monidInputId = useId();
  const tikhubInputId = useId();
  const aiBaseInputId = useId();
  const aiModelInputId = useId();
  const aiKeyInputId = useId();

  const [monidBalance, setMonidBalance] = useState<ConnectivityStatus | null>(null);
  const [monidBalanceErr, setMonidBalanceErr] = useState<string | null>(null);
  const [loadingBalance, setLoadingBalance] = useState(false);
  const loadingBalanceRef = useRef(false);

  const [tikhubUsage, setTikhubUsage] = useState<TikHubBudgetUsageDto | null>(null);

  const [monidDraft, setMonidDraft] = useState('');
  const [tikhubDraft, setTikhubDraft] = useState('');
  const [aiKeyDraft, setAiKeyDraft] = useState('');
  const [aiBaseUrl, setAiBaseUrl] = useState(
    creds?.ai.baseUrl || DEFAULT_DEEPSEEK_BASE_URL,
  );
  const [aiModel, setAiModel] = useState(creds?.ai.model || DEFAULT_AI_MODEL);

  const [credFeedback, setCredFeedback] = useState<string | null>(null);
  const [credError, setCredError] = useState<string | null>(null);
  const [busyCred, setBusyCred] = useState(false);
  const busyCredRef = useRef(false);

  const [envReport, setEnvReport] = useState<LocalEnvironmentReportDto | null>(null);
  const [loadingEnv, setLoadingEnv] = useState(false);
  const loadingEnvRef = useRef(false);
  const [copiedToolId, setCopiedToolId] = useState<string | null>(null);
  const [copyFailedToolId, setCopyFailedToolId] = useState<string | null>(null);
  const copyTimerRef = useRef<number | null>(null);
  const commandInputRefs = useRef<Record<string, HTMLInputElement | null>>({});
  const [confirmRemoveProvider, setConfirmRemoveProvider] = useState<
    'monid' | 'tikHub' | 'ai' | null
  >(null);

  useEffect(
    () => () => {
      if (copyTimerRef.current !== null) {
        window.clearTimeout(copyTimerRef.current);
      }
    },
    [],
  );

  useEffect(() => {
    if (creds?.ai.baseUrl) setAiBaseUrl(creds.ai.baseUrl);
    if (creds?.ai.model) setAiModel(creds.ai.model);
  }, [creds?.ai.baseUrl, creds?.ai.model]);

  const loadMonidBalance = async () => {
    if (!creds?.monid.configured) {
      setMonidBalance(null);
      return;
    }
    if (loadingBalanceRef.current || loadingBalance) return;
    loadingBalanceRef.current = true;
    setLoadingBalance(true);
    setMonidBalanceErr(null);
    try {
      const status = await getMonidWalletBalance();
      setMonidBalance(status);
    } catch (err) {
      setMonidBalance(null);
      setMonidBalanceErr(err instanceof Error ? err.message : String(err));
    } finally {
      loadingBalanceRef.current = false;
      setLoadingBalance(false);
    }
  };

  const loadTikhubUsage = async () => {
    try {
      const usage = await getTikHubMonthlyUsage();
      setTikhubUsage(usage);
    } catch {
      // Non-blocking
    }
  };

  const runEnvCheck = async () => {
    if (loadingEnvRef.current || loadingEnv) return;
    loadingEnvRef.current = true;
    setLoadingEnv(true);
    try {
      const rep = await checkLocalEnvironment();
      setEnvReport(rep);
    } catch {
      // Handled gracefully
    } finally {
      loadingEnvRef.current = false;
      setLoadingEnv(false);
    }
  };

  useEffect(() => {
    void loadTikhubUsage();
    void runEnvCheck();
  }, []);

  useEffect(() => {
    if (creds?.monid.configured) {
      void loadMonidBalance();
    } else {
      setMonidBalance(null);
      setMonidBalanceErr(null);
    }
  }, [creds?.monid.configured]);

  const handleDataSourceChange = async (dataSource: DataSourcePreference) => {
    if (busyCredRef.current || busyCred) return;
    busyCredRef.current = true;
    setBusyCred(true);
    setCredError(null);
    setCredFeedback(null);
    try {
      await saveCredentials({ dataSource });
      await refreshSnapshot();
      setCredFeedback(`已切换主数据源为：${dataSource}`);
    } catch (err) {
      setCredError(err instanceof Error ? err.message : String(err));
    } finally {
      busyCredRef.current = false;
      setBusyCred(false);
    }
  };

  const handleSaveProviderKey = async (provider: 'monid' | 'tikHub') => {
    if (busyCredRef.current || busyCred) return;
    const raw = provider === 'monid' ? monidDraft : tikhubDraft;
    const clean = stripBearerPrefix(raw);
    if (!clean) return;

    busyCredRef.current = true;
    setBusyCred(true);
    setCredError(null);
    setCredFeedback(null);
    try {
      await saveCredentials({
        ...(provider === 'monid'
          ? { monidApiKey: { action: 'set', value: clean } }
          : { tikhubApiKey: { action: 'set', value: clean } }),
        ...(creds?.canPersist ? { preferLocalFile: true } : {}),
      });
      if (provider === 'monid') setMonidDraft('');
      else setTikhubDraft('');
      await refreshSnapshot();
      setCredFeedback(`${provider === 'monid' ? 'Monid' : 'TikHub'} 密钥已保存（仅展示掩码）。`);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      setCredError(redactSecretFromMessage(msg, clean));
    } finally {
      busyCredRef.current = false;
      setBusyCred(false);
    }
  };

  const handleTestProviderKey = async (provider: 'monid' | 'tikHub') => {
    if (busyCredRef.current || busyCred) return;
    const raw = provider === 'monid' ? monidDraft : tikhubDraft;
    const clean = stripBearerPrefix(raw);
    busyCredRef.current = true;
    setBusyCred(true);
    setCredError(null);
    setCredFeedback(null);
    try {
      const res = await testGatewayConnection({
        source: provider,
        temporaryApiKey: clean || null,
      });
      if (res.ok) {
        setCredFeedback(res.summary || '网关连通测试通过');
      } else {
        setCredError(redactSecretFromMessage(res.summary || '测试未通过', clean));
      }
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      setCredError(redactSecretFromMessage(msg, clean));
    } finally {
      busyCredRef.current = false;
      setBusyCred(false);
    }
  };

  const handleRemoveProviderKey = async (provider: 'monid' | 'tikHub' | 'ai') => {
    if (busyCredRef.current || busyCred) return;
    busyCredRef.current = true;
    setBusyCred(true);
    setCredError(null);
    setCredFeedback(null);
    try {
      await saveCredentials({
        ...(provider === 'monid'
          ? { monidApiKey: { action: 'remove' } }
          : provider === 'tikHub'
            ? { tikhubApiKey: { action: 'remove' } }
            : { aiApiKey: { action: 'remove' } }),
      });
      setConfirmRemoveProvider(null);
      await refreshSnapshot();
      setCredFeedback('已清除保存的密钥。');
    } catch (err) {
      setCredError(err instanceof Error ? err.message : String(err));
    } finally {
      busyCredRef.current = false;
      setBusyCred(false);
    }
  };

  const handleTestAi = async () => {
    if (busyCredRef.current || busyCred) return;
    const clean = stripBearerPrefix(aiKeyDraft);
    busyCredRef.current = true;
    setBusyCred(true);
    setCredError(null);
    setCredFeedback(null);
    try {
      const res = await testAiConnection({
        baseUrl: aiBaseUrl.trim() || null,
        model: aiModel.trim() || null,
        apiKey: clean || null,
      });
      if (res.ok) {
        setCredFeedback(res.message);
      } else {
        setCredError(redactSecretFromMessage(res.message, clean));
      }
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      setCredError(redactSecretFromMessage(msg, clean));
    } finally {
      busyCredRef.current = false;
      setBusyCred(false);
    }
  };

  const handleSaveAi = async () => {
    if (busyCredRef.current || busyCred) return;
    const clean = stripBearerPrefix(aiKeyDraft);
    busyCredRef.current = true;
    setBusyCred(true);
    setCredError(null);
    setCredFeedback(null);
    try {
      await saveCredentials({
        ...(clean ? { aiApiKey: { action: 'set', value: clean } } : {}),
        aiBaseUrl: aiBaseUrl.trim()
          ? { action: 'set', value: aiBaseUrl.trim() }
          : { action: 'resetDefault' },
        aiModel: aiModel.trim()
          ? { action: 'set', value: aiModel.trim() }
          : { action: 'resetDefault' },
        ...(creds?.canPersist ? { preferLocalFile: true } : {}),
      });
      setAiKeyDraft('');
      await refreshSnapshot();
      setCredFeedback('AI 配置已保存。');
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      setCredError(redactSecretFromMessage(msg, clean));
    } finally {
      busyCredRef.current = false;
      setBusyCred(false);
    }
  };

  const handleMigrateKeychain = async () => {
    if (busyCredRef.current || busyCred) return;
    busyCredRef.current = true;
    setBusyCred(true);
    setCredError(null);
    setCredFeedback(null);
    try {
      const res = await migrateKeychainCredentials();
      await refreshSnapshot();
      setCredFeedback(
        res.migratedProviders.length > 0
          ? `已将 ${res.migratedProviders.join('、')} 从系统钥匙串迁移至本机安全存储。`
          : '未发现需要迁移的钥匙串凭据。',
      );
    } catch (err) {
      setCredError(err instanceof Error ? err.message : String(err));
    } finally {
      busyCredRef.current = false;
      setBusyCred(false);
    }
  };

  const handleCopyCommand = async (toolId: string, cmd: string) => {
    if (copyTimerRef.current !== null) {
      window.clearTimeout(copyTimerRef.current);
      copyTimerRef.current = null;
    }

    let copied = false;
    if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
      try {
        await navigator.clipboard.writeText(cmd);
        copied = true;
      } catch {
        copied = false;
      }
    }

    if (!copied) {
      const inputEl = commandInputRefs.current[toolId];
      if (inputEl) {
        inputEl.focus();
        inputEl.select();
        inputEl.setSelectionRange?.(0, cmd.length);
      }
      try {
        if (typeof document !== 'undefined' && typeof document.execCommand === 'function') {
          copied = document.execCommand('copy');
        }
      } catch {
        copied = false;
      }
    }

    if (copied) {
      setCopyFailedToolId(null);
      setCopiedToolId(toolId);
    } else {
      setCopiedToolId(null);
      setCopyFailedToolId(toolId);
    }

    copyTimerRef.current = window.setTimeout(() => {
      setCopiedToolId(null);
      setCopyFailedToolId(null);
      copyTimerRef.current = null;
    }, 3500);
  };

  const hasKeychainProvider =
    Boolean(creds?.usesKeychain) &&
    (creds?.monid.source === 'keychain' ||
      creds?.tikhub.source === 'keychain' ||
      creds?.ai.source === 'keychain');

  const tikhubPct =
    tikhubUsage && tikhubUsage.limit > 0
      ? Math.min(100, Math.round((tikhubUsage.used / tikhubUsage.limit) * 100))
      : 0;
  const tikhubFillClass =
    tikhubPct >= 100
      ? 'sketch-progress-fill sketch-progress-fill--danger'
      : tikhubPct >= 85
        ? 'sketch-progress-fill sketch-progress-fill--warning'
        : 'sketch-progress-fill';

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
      {/* Dual Data Source Routing & Live Balances */}
      <SketchCard
        variant="raised"
        style={{ display: 'flex', flexDirection: 'column', gap: '14px' }}
        data-testid="settings-datasource-card"
      >
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '12px', flexWrap: 'wrap' }}>
          <div>
            <h2 style={{ margin: 0, fontSize: '15px', fontWeight: 600 }}>BYOK 密钥与数据源</h2>
            <p style={{ margin: '4px 0 0', fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
              当前主数据源：{creds?.dataSource ?? 'auto'} · 仅展示掩码预览
              {creds?.dataSourceFromEnv ? '（当前由环境变量 INCHWISE_DATA_SOURCE 控制）' : ''}
            </p>
          </div>
          <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
            {hasKeychainProvider ? (
              <SketchButton
                variant="quiet"
                size="sm"
                onClick={() => void handleMigrateKeychain()}
                disabled={busyCred}
                data-testid="migrate-keychain-btn"
              >
                转为免密保存…
              </SketchButton>
            ) : null}
            <SketchButton
              variant="primaryInk"
              size="sm"
              onClick={() => openSetupWizard(1)}
              data-testid="reopen-wizard-btn"
            >
              重新打开首次引导
            </SketchButton>
          </div>
        </div>

        {/* Data Source Preference 3-way selector */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
          <span style={{ fontSize: '12px', fontWeight: 600 }}>数据源路由策略</span>
          <div className="sketch-chip-row" role="group" aria-label="主数据源选择">
            {(
              [
                {
                  id: 'auto',
                  label: '自动（Monid 优先 + TikHub 异常安全兜底）',
                },
                { id: 'monid', label: '仅使用 Monid' },
                { id: 'tikHub', label: '仅使用 TikHub' },
              ] as const
            ).map((opt) => (
              <button
                key={opt.id}
                type="button"
                className="sketch-chip"
                aria-pressed={creds?.dataSource === opt.id}
                disabled={busyCred || Boolean(creds?.dataSourceFromEnv)}
                onClick={() => void handleDataSourceChange(opt.id)}
                data-testid={`datasource-option-${opt.id}`}
              >
                {opt.label}
              </button>
            ))}
          </div>
        </div>

        {credFeedback ? (
          <div
            className="sketch-feedback sketch-feedback--ok"
            role="status"
            data-testid="settings-cred-feedback"
          >
            {credFeedback}
          </div>
        ) : null}
        {credError ? (
          <div
            className="sketch-feedback sketch-feedback--error"
            role="alert"
            data-testid="settings-cred-error"
          >
            {credError}
          </div>
        ) : null}

        {/* Monid Balance + Key Management */}
        <div
          className="sketch-card sketch-card--subtle"
          style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}
          data-testid="monid-settings-box"
        >
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '8px' }}>
            <div>
              <strong>Monid</strong>
              <span style={{ marginLeft: '8px', fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
                来源：{creds ? SOURCE_LABELS[creds.monid.source] : '—'}
                {creds?.monid.configured
                  ? ` · ${creds.monid.maskedPreview ?? '已配置'}`
                  : ''}
              </span>
            </div>
            <div style={{ display: 'flex', gap: '6px', alignItems: 'center' }}>
              {creds?.monid.configured ? (
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => void loadMonidBalance()}
                  disabled={loadingBalance}
                  data-testid="refresh-monid-balance-btn"
                >
                  {loadingBalance ? '查询中…' : '刷新余额'}
                </SketchButton>
              ) : null}
              <SketchButton
                variant="inline"
                size="sm"
                onClick={() =>
                  void openExternalUrl(monidBalance?.topupUrl || 'https://monid.ai').catch(
                    (err) =>
                      setCredError(err instanceof Error ? err.message : String(err)),
                  )
                }
                data-testid="monid-topup-link"
              >
                前往充值 ↗
              </SketchButton>
            </div>
          </div>

          {monidBalance ? (
            <div style={{ fontSize: '12px' }} data-testid="monid-balance-info">
              可用余额：
              <strong className="tabular-nums">
                <TabularNumber value={monidBalance.balanceUsd} format="currencyUsd" />
              </strong>
              {monidBalance.heldUsd !== null ? (
                <span>
                  {' '}
                  · 冻结{' '}
                  <TabularNumber value={monidBalance.heldUsd} format="currencyUsd" />
                </span>
              ) : null}
              {monidBalance.freeCreditUsd !== null ? (
                <span>
                  {' '}
                  · 赠送{' '}
                  <TabularNumber value={monidBalance.freeCreditUsd} format="currencyUsd" />
                </span>
              ) : null}
              {monidBalance.summary &&
              !(monidBalance.balanceUsd !== null &&
                monidBalance.summary.includes(monidBalance.balanceUsd.toFixed(2))) ? (
                ` · ${monidBalance.summary}`
              ) : ''}
            </div>
          ) : monidBalanceErr ? (
            <div style={{ fontSize: '12px', color: 'var(--sketch-negative-red)' }}>
              余额查询失败：{monidBalanceErr}
            </div>
          ) : null}

          <div style={{ display: 'flex', gap: '8px', alignItems: 'center', flexWrap: 'wrap' }}>
            <label htmlFor={monidInputId} className="visually-hidden">
              Monid API Key
            </label>
            <input
              id={monidInputId}
              type="password"
              className="sketch-input sketch-mono"
              style={{ flex: '1 1 220px' }}
              value={monidDraft}
              onChange={(e) => setMonidDraft(e.target.value)}
              placeholder="输入新 Monid Key（留空保留现有）"
              disabled={!creds?.canPersist || creds?.monid.source === 'environment'}
              autoComplete="off"
              data-testid="settings-monid-input"
            />
            <SketchButton
              variant="quiet"
              size="sm"
              onClick={() => void handleTestProviderKey('monid')}
              disabled={busyCred || (!monidDraft.trim() && !creds?.monid.configured)}
              data-testid="settings-test-monid-btn"
            >
              测试连接
            </SketchButton>
            <SketchButton
              variant="primaryInk"
              size="sm"
              onClick={() => void handleSaveProviderKey('monid')}
              disabled={busyCred || !monidDraft.trim() || !creds?.canPersist}
              data-testid="settings-save-monid-btn"
            >
              保存
            </SketchButton>
            {creds?.monid.configured && creds.canPersist && creds.monid.source !== 'environment' ? (
              confirmRemoveProvider === 'monid' ? (
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => void handleRemoveProviderKey('monid')}
                  disabled={busyCred}
                  data-testid="settings-confirm-remove-monid-btn"
                >
                  确认清除
                </SketchButton>
              ) : (
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => setConfirmRemoveProvider('monid')}
                  data-testid="settings-remove-monid-btn"
                >
                  清除
                </SketchButton>
              )
            ) : null}
          </div>
        </div>

        {/* TikHub Quota 5000 Progress Bar + Key Management */}
        <div
          className="sketch-card sketch-card--subtle"
          style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}
          data-testid="tikhub-settings-box"
        >
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '8px' }}>
            <div>
              <strong>TikHub</strong>
              <span style={{ marginLeft: '8px', fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
                来源：{creds ? SOURCE_LABELS[creds.tikhub.source] : '—'}
                {creds?.tikhub.configured
                  ? ` · ${creds.tikhub.maskedPreview ?? '已配置'}`
                  : ''}
              </span>
            </div>
            <span style={{ fontSize: '12px', color: 'var(--sketch-ink-muted)' }} className="tabular-nums">
              本月已用 {tikhubUsage?.used ?? 0} / {tikhubUsage?.limit ?? 5000} 次 · 约{' '}
              <TabularNumber value={tikhubUsage?.estimatedUsd ?? 0} format="currencyUsd" />
            </span>
          </div>

          <div
            className="sketch-progress-track"
            style={{ width: '100%', height: '8px' }}
            role="progressbar"
            aria-valuenow={tikhubPct}
            aria-valuemin={0}
            aria-valuemax={100}
            aria-label="TikHub 本月调用配额"
            data-testid="tikhub-quota-progress"
          >
            <div className={tikhubFillClass} style={{ width: `${tikhubPct}%` }} />
          </div>
          <div style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)' }}>
            每月上限 5,000 次（约 $50）；超额将自动暂停请求以免超支。
          </div>

          <div style={{ display: 'flex', gap: '8px', alignItems: 'center', flexWrap: 'wrap' }}>
            <label htmlFor={tikhubInputId} className="visually-hidden">
              TikHub API Key
            </label>
            <input
              id={tikhubInputId}
              type="password"
              className="sketch-input sketch-mono"
              style={{ flex: '1 1 220px' }}
              value={tikhubDraft}
              onChange={(e) => setTikhubDraft(e.target.value)}
              placeholder="输入新 TikHub Token（留空保留现有）"
              disabled={!creds?.canPersist || creds?.tikhub.source === 'environment'}
              autoComplete="off"
              data-testid="settings-tikhub-input"
            />
            <SketchButton
              variant="quiet"
              size="sm"
              onClick={() => void handleTestProviderKey('tikHub')}
              disabled={busyCred || (!tikhubDraft.trim() && !creds?.tikhub.configured)}
            >
              测试连接
            </SketchButton>
            <SketchButton
              variant="primaryInk"
              size="sm"
              onClick={() => void handleSaveProviderKey('tikHub')}
              disabled={busyCred || !tikhubDraft.trim() || !creds?.canPersist}
              data-testid="settings-save-tikhub-btn"
            >
              保存
            </SketchButton>
            {creds?.tikhub.configured && creds.canPersist && creds.tikhub.source !== 'environment' ? (
              confirmRemoveProvider === 'tikHub' ? (
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => void handleRemoveProviderKey('tikHub')}
                  disabled={busyCred}
                >
                  确认清除
                </SketchButton>
              ) : (
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => setConfirmRemoveProvider('tikHub')}
                >
                  清除
                </SketchButton>
              )
            ) : null}
          </div>
        </div>

        {/* AI Configuration */}
        <div
          className="sketch-card sketch-card--subtle"
          style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}
          data-testid="ai-settings-box"
        >
          <div>
            <strong>AI 复盘与对标拆解模型</strong>
            <span style={{ marginLeft: '8px', fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
              来源：{creds ? SOURCE_LABELS[creds.ai.source] : '—'}
              {creds?.ai.configured ? ` · ${creds.ai.maskedPreview ?? '已配置'}` : ''}
            </span>
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '8px' }}>
            <div className="sketch-field">
              <label htmlFor={aiBaseInputId} className="sketch-field-label">
                Base URL
              </label>
              <input
                id={aiBaseInputId}
                type="text"
                className="sketch-input sketch-mono"
                value={aiBaseUrl}
                onChange={(e) => setAiBaseUrl(e.target.value)}
                disabled={Boolean(creds?.ai.baseUrlFromEnv)}
              />
            </div>
            <div className="sketch-field">
              <label htmlFor={aiModelInputId} className="sketch-field-label">
                Model
              </label>
              <input
                id={aiModelInputId}
                type="text"
                className="sketch-input sketch-mono"
                value={aiModel}
                onChange={(e) => setAiModel(e.target.value)}
                disabled={Boolean(creds?.ai.modelFromEnv)}
              />
            </div>
          </div>

          <div style={{ display: 'flex', gap: '8px', alignItems: 'center', flexWrap: 'wrap' }}>
            <label htmlFor={aiKeyInputId} className="visually-hidden">
              AI API Key
            </label>
            <input
              id={aiKeyInputId}
              type="password"
              className="sketch-input sketch-mono"
              style={{ flex: '1 1 220px' }}
              value={aiKeyDraft}
              onChange={(e) => setAiKeyDraft(e.target.value)}
              placeholder="输入新 AI API Key（留空仅更新 URL/Model）"
              disabled={!creds?.canPersist || creds?.ai.source === 'environment'}
              autoComplete="off"
              data-testid="settings-ai-key-input"
            />
            <SketchButton
              variant="quiet"
              size="sm"
              onClick={() => void handleTestAi()}
              disabled={busyCred || (!aiKeyDraft.trim() && !creds?.ai.configured)}
              data-testid="settings-test-ai-btn"
            >
              测试 AI 连接
            </SketchButton>
            <SketchButton
              variant="primaryInk"
              size="sm"
              onClick={() => void handleSaveAi()}
              disabled={busyCred || !creds?.canPersist}
              data-testid="settings-save-ai-btn"
            >
              保存 AI 配置
            </SketchButton>
          </div>
        </div>
      </SketchCard>

      {!creds?.monid.configured && !creds?.tikhub.configured ? (
        <KeySetupPrompt kind="gateway" variant="banner" />
      ) : null}
      {!creds?.ai.configured ? (
        <KeySetupPrompt kind="ai" variant="banner" testId="goto-configure-ai-key" />
      ) : null}

      {/* Local Environment Check (yt-dlp / ffmpeg / node / chrome-edge) */}
      <SketchCard
        variant="raised"
        style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}
        data-testid="local-environment-card"
      >
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '12px' }}>
          <div>
            <h2 style={{ margin: 0, fontSize: '15px', fontWeight: 600 }}>
              本地依赖环境（{envReport?.readyCount ?? 0} / {envReport?.totalCount ?? 4} 就绪）
            </h2>
            <p style={{ margin: '2px 0 0', fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
              平台：{envReport?.platform ?? '检测中…'} · 支持 yt-dlp、FFmpeg、Node.js (&ge; 22.5) 与 Chrome/Edge
            </p>
          </div>
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={() => void runEnvCheck()}
            disabled={loadingEnv}
            data-testid="recheck-env-btn"
          >
            {loadingEnv ? '检测中…' : '重新检测'}
          </SketchButton>
        </div>

        <div className="sketch-tool-grid">
          {(envReport?.tools ?? []).map((tool) => {
            const badgeClass =
              tool.status === 'ready' ? 'sketch-badge sketch-badge--ok' : 'sketch-badge sketch-badge--warn';
            const statusText =
              tool.status === 'ready'
                ? '已就绪'
                : tool.status === 'outdated'
                  ? '版本过旧'
                  : '未安装';

            return (
              <div
                key={tool.id}
                className="sketch-tool-card"
                data-testid={`env-tool-${tool.id}`}
              >
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '6px' }}>
                  <strong style={{ fontSize: '13px' }}>{tool.name}</strong>
                  <span className={badgeClass}>{statusText}</span>
                </div>
                <div style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)' }} title={tool.path ?? undefined}>
                  {tool.version ? `版本 ${tool.version}` : tool.requirement ? `要求 ${tool.requirement}` : '未检测到可执行文件'}
                  {' · '}
                  {tool.hint}
                </div>
                {tool.installCommand ? (
                  <>
                    <div className="sketch-command-box" data-testid={`env-cmd-${tool.id}`}>
                      <input
                        ref={(el) => {
                          commandInputRefs.current[tool.id] = el;
                        }}
                        type="text"
                        readOnly
                        value={tool.installCommand}
                        aria-label={`${tool.name} 安装命令`}
                        data-testid={`env-cmd-input-${tool.id}`}
                        onClick={(e) => e.currentTarget.select()}
                        style={{
                          border: 0,
                          background: 'transparent',
                          color: 'inherit',
                          font: 'inherit',
                          width: '100%',
                          minWidth: 0,
                          padding: 0,
                        }}
                      />
                      <span className="visually-hidden" aria-hidden="true">
                        {tool.installCommand}
                      </span>
                      <SketchButton
                        variant="quiet"
                        size="sm"
                        onClick={() => void handleCopyCommand(tool.id, tool.installCommand!)}
                        data-testid={`copy-env-cmd-${tool.id}`}
                      >
                        {copiedToolId === tool.id ? '已复制' : '复制命令'}
                      </SketchButton>
                    </div>
                    <div
                      role="status"
                      aria-live="polite"
                      data-testid={`copy-env-status-${tool.id}`}
                      className={
                        copiedToolId === tool.id || copyFailedToolId === tool.id
                          ? 'sketch-field-hint'
                          : 'visually-hidden'
                      }
                      style={
                        copyFailedToolId === tool.id
                          ? { color: 'var(--sketch-warning-amber)' }
                          : copiedToolId === tool.id
                            ? { color: 'var(--sketch-positive-green)' }
                            : undefined
                      }
                    >
                      {copiedToolId === tool.id
                        ? `已复制：${tool.installCommand}`
                        : copyFailedToolId === tool.id
                          ? '剪贴板不可用，已选中命令请手动复制'
                          : ''}
                    </div>
                  </>
                ) : null}
              </div>
            );
          })}
        </div>
      </SketchCard>
    </div>
  );
}
