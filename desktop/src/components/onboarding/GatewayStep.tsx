import { useEffect, useId, useRef, useState } from 'react';
import {
  openExternalUrl,
  testGatewayConnection,
  type ConnectivityStatus,
  type CredentialStatusSnapshot,
  type GatewaySource,
} from '../../api';
import { SketchButton } from '../sketchbook';

export type GatewayChoice = 'monid' | 'tikHub' | 'none';

export interface GatewayStepProps {
  choice: GatewayChoice;
  onChoiceChange: (choice: GatewayChoice) => void;
  monidKey: string;
  onMonidKeyChange: (val: string) => void;
  tikhubKey: string;
  onTikhubKeyChange: (val: string) => void;
  credentialsStatus: CredentialStatusSnapshot | null;
  resetNonce?: number;
}

export function stripBearerPrefix(raw: string): string {
  return raw.trim().replace(/^Bearer\s+/i, '').trim();
}

export function redactSecretFromMessage(message: string, secret: string): string {
  const clean = stripBearerPrefix(secret);
  if (!clean) return message;
  return message.split(clean).join('[已脱敏密钥]');
}

interface TestState {
  status: 'idle' | 'testing' | 'ok' | 'error';
  message: string;
  connectivity?: ConnectivityStatus;
}

export function GatewayStep({
  choice,
  onChoiceChange,
  monidKey,
  onMonidKeyChange,
  tikhubKey,
  onTikhubKeyChange,
  credentialsStatus,
  resetNonce,
}: GatewayStepProps) {
  const keyInputId = useId();
  const keyHintId = useId();
  const [showKey, setShowKey] = useState(false);
  const [linkError, setLinkError] = useState<string | null>(null);
  const [testState, setTestState] = useState<TestState>({ status: 'idle', message: '' });
  const requestSeqRef = useRef(0);
  const prevChoiceRef = useRef(choice);

  useEffect(() => {
    if (resetNonce === undefined) return;
    requestSeqRef.current += 1;
    setTestState({ status: 'idle', message: '' });
    setLinkError(null);
    setShowKey(false);
  }, [resetNonce]);

  useEffect(() => {
    if (prevChoiceRef.current !== choice) {
      prevChoiceRef.current = choice;
      requestSeqRef.current += 1;
      setTestState({ status: 'idle', message: '' });
    }
  }, [choice]);

  useEffect(() => {
    return () => {
      requestSeqRef.current += 1;
    };
  }, []);

  const handleSelectChoice = (next: GatewayChoice) => {
    if (next !== choice) {
      prevChoiceRef.current = next;
      requestSeqRef.current += 1;
      setTestState({ status: 'idle', message: '' });
    }
    onChoiceChange(next);
  };

  const activeSecret = choice === 'monid' ? monidKey : choice === 'tikHub' ? tikhubKey : '';
  const activeSavedStatus =
    choice === 'monid'
      ? credentialsStatus?.monid
      : choice === 'tikHub'
        ? credentialsStatus?.tikhub
        : null;

  const handleOpenSite = async (url: string) => {
    setLinkError(null);
    try {
      await openExternalUrl(url);
    } catch (err) {
      setLinkError(err instanceof Error ? err.message : String(err));
    }
  };

  const handleTestConnection = async () => {
    if (choice === 'none') return;
    const source: GatewaySource = choice;
    const cleanedKey = stripBearerPrefix(activeSecret);
    const seq = ++requestSeqRef.current;

    setTestState({ status: 'testing', message: '正在测试网关连接…' });
    try {
      const result = await testGatewayConnection({
        source,
        temporaryApiKey: cleanedKey || null,
      });
      if (seq !== requestSeqRef.current) {
        return;
      }
      if (result.ok) {
        setTestState({
          status: 'ok',
          message: result.summary || '连接成功',
          connectivity: result,
        });
      } else {
        setTestState({
          status: 'error',
          message: redactSecretFromMessage(
            result.summary || '网关测试未通过',
            cleanedKey,
          ),
        });
      }
    } catch (err) {
      if (seq !== requestSeqRef.current) {
        return;
      }
      const rawMessage = err instanceof Error ? err.message : String(err);
      setTestState({
        status: 'error',
        message: redactSecretFromMessage(rawMessage, cleanedKey),
      });
    }
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
      <div>
        <h2 style={{ margin: 0, fontSize: '15px', fontWeight: 600 }}>
          第 1 步：选择数据采集方式（可随时更换或组合兜底）
        </h2>
        <p style={{ margin: '4px 0 0', fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
          全部密钥仅保存在本机安全存储中，不会上传至第三方服务器。
        </p>
      </div>

      <div className="sketch-option-grid" role="radiogroup" aria-label="数据网关选择">
        {/* Monid */}
        <div
          className="sketch-option-card"
          data-selected={choice === 'monid' ? 'true' : 'false'}
        >
          <button
            type="button"
            className="sketch-option-select-btn"
            data-selected={choice === 'monid' ? 'true' : 'false'}
            data-testid="gateway-option-monid"
            role="radio"
            aria-checked={choice === 'monid'}
            onClick={() => handleSelectChoice('monid')}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '8px', width: '100%' }}>
              <strong style={{ fontSize: '14px' }}>Monid（推荐）</strong>
              <span className="sketch-step-pill">单一钱包</span>
            </div>
            <p style={{ margin: 0, fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
              按量计费单一钱包，约 $0.002/次，支持 B站/小红书/抖音/视频号/YouTube/TikTok。
            </p>
          </button>
          <div style={{ marginTop: 'auto', display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '8px', flexWrap: 'wrap' }}>
            <span
              className="sketch-mono"
              style={{
                fontSize: '11px',
                color: 'var(--sketch-ink-muted)',
                minWidth: 0,
                overflow: 'hidden',
                textOverflow: 'ellipsis',
              }}
            >
              https://monid.ai
            </span>
            <SketchButton
              variant="inline"
              size="sm"
              onClick={() => void handleOpenSite('https://monid.ai')}
              data-testid="open-monid-url"
            >
              前往获取 ↗
            </SketchButton>
          </div>
        </div>

        {/* TikHub */}
        <div
          className="sketch-option-card"
          data-selected={choice === 'tikHub' ? 'true' : 'false'}
        >
          <button
            type="button"
            className="sketch-option-select-btn"
            data-selected={choice === 'tikHub' ? 'true' : 'false'}
            data-testid="gateway-option-tikhub"
            role="radio"
            aria-checked={choice === 'tikHub'}
            onClick={() => handleSelectChoice('tikHub')}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '8px', width: '100%' }}>
              <strong style={{ fontSize: '14px' }}>TikHub</strong>
              <span className="sketch-step-pill">直连 6 平台</span>
            </div>
            <p style={{ margin: 0, fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
              按次/点数计费，约 $0.01/次，本地内置月 5,000 次预算护栏，直连全 6 平台。
            </p>
          </button>
          <div style={{ marginTop: 'auto', display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '8px', flexWrap: 'wrap' }}>
            <span
              className="sketch-mono"
              style={{
                fontSize: '11px',
                color: 'var(--sketch-ink-muted)',
                minWidth: 0,
                overflow: 'hidden',
                textOverflow: 'ellipsis',
              }}
            >
              https://api.tikhub.io
            </span>
            <SketchButton
              variant="inline"
              size="sm"
              onClick={() => void handleOpenSite('https://api.tikhub.io')}
              data-testid="open-tikhub-url"
            >
              前往获取 ↗
            </SketchButton>
          </div>
        </div>

        {/* None / Local Free */}
        <div
          className="sketch-option-card"
          data-selected={choice === 'none' ? 'true' : 'false'}
        >
          <button
            type="button"
            className="sketch-option-select-btn"
            data-selected={choice === 'none' ? 'true' : 'false'}
            data-testid="gateway-option-none"
            role="radio"
            aria-checked={choice === 'none'}
            onClick={() => handleSelectChoice('none')}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '8px', width: '100%' }}>
              <strong style={{ fontSize: '14px' }}>暂不配密钥</strong>
              <span className="sketch-step-pill">本地免费</span>
            </div>
            <p style={{ margin: 0, fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
              使用浏览器助手扫码 + 手动录入（支持 万/w/千/k）+ CSV 导入，零外网请求。
            </p>
          </button>
          <span style={{ marginTop: 'auto', fontSize: '11px', color: 'var(--sketch-ink-muted)' }}>
            随时可在页面内点击「去配置密钥…」补配
          </span>
        </div>
      </div>

      {linkError ? (
        <div className="sketch-feedback sketch-feedback--error" role="alert">
          无法打开外部链接：{linkError}
        </div>
      ) : null}

      {choice !== 'none' ? (
        <div
          className="sketch-card sketch-card--subtle"
          style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}
        >
          <div className="sketch-field">
            <label htmlFor={keyInputId} className="sketch-field-label">
              {choice === 'monid' ? 'Monid API Key' : 'TikHub API Key'}
            </label>
            <span id={keyHintId} className="sketch-field-hint">
              {choice === 'monid'
                ? '示例前缀：monid_live_...（若误复制了 "Bearer " 前缀会自动清理）'
                : '输入 TikHub Token（若误复制了 "Bearer " 前缀会自动清理）'}
              {activeSavedStatus?.configured
                ? ` · 当前已配置（${activeSavedStatus.maskedPreview ?? '已隐藏'}），留空将保留现有密钥`
                : ''}
            </span>
            <div style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
              <input
                id={keyInputId}
                type={showKey ? 'text' : 'password'}
                className="sketch-input sketch-mono"
                value={activeSecret}
                onChange={(e) => {
                  const val = e.target.value;
                  if (choice === 'monid') {
                    onMonidKeyChange(val);
                  } else {
                    onTikhubKeyChange(val);
                  }
                }}
                placeholder={
                  choice === 'monid' ? 'monid_live_...' : '输入 TikHub API Key'
                }
                aria-describedby={keyHintId}
                autoComplete="off"
                spellCheck={false}
              />
              <SketchButton
                variant="quiet"
                size="sm"
                onClick={() => setShowKey((prev) => !prev)}
              >
                {showKey ? '隐藏' : '显示'}
              </SketchButton>
              <SketchButton
                variant="quiet"
                size="sm"
                onClick={() => void handleTestConnection()}
                disabled={!stripBearerPrefix(activeSecret) && !activeSavedStatus?.configured}
                aria-busy={testState.status === 'testing'}
                data-testid="test-gateway-btn"
              >
                {testState.status === 'testing' ? '测试中…' : '测试连接'}
              </SketchButton>
            </div>
          </div>

          {testState.status === 'ok' ? (
            <div
              className="sketch-feedback sketch-feedback--ok"
              role="status"
              data-testid="gateway-test-feedback"
            >
              {testState.message}
              {testState.connectivity?.balanceUsd != null
                ? ` · 可用余额 $${testState.connectivity.balanceUsd.toFixed(2)}`
                : ''}
            </div>
          ) : null}

          {testState.status === 'error' ? (
            <div
              className="sketch-feedback sketch-feedback--error"
              role="alert"
              data-testid="gateway-test-feedback"
            >
              {testState.message}
            </div>
          ) : null}
        </div>
      ) : (
        <div className="sketch-card sketch-card--subtle" data-testid="gateway-none-note">
          <p style={{ margin: 0, fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
            已选择本地模式：跳过网关测试与凭据写入，你可以直接进入工作区开始手动录入或绑定浏览器助手。
          </p>
        </div>
      )}
    </div>
  );
}
