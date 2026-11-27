import { useEffect, useId, useRef, useState } from 'react';
import { testAiConnection, type CredentialStatusSnapshot } from '../../api';
import { SketchButton } from '../sketchbook';
import { redactSecretFromMessage, stripBearerPrefix } from './GatewayStep';

export type AiPreset = 'deepseek' | 'openaiCompatible';

export const DEFAULT_DEEPSEEK_BASE_URL = 'https://api.deepseek.com';
export const DEFAULT_AI_MODEL = 'deepseek-flash';

export interface AiStepProps {
  preset: AiPreset;
  onPresetChange: (preset: AiPreset) => void;
  baseUrl: string;
  onBaseUrlChange: (val: string) => void;
  model: string;
  onModelChange: (val: string) => void;
  apiKey: string;
  onApiKeyChange: (val: string) => void;
  credentialsStatus: CredentialStatusSnapshot | null;
  resetNonce?: number;
}

interface AiTestState {
  status: 'idle' | 'testing' | 'ok' | 'error';
  message: string;
}

export function AiStep({
  preset,
  onPresetChange,
  baseUrl,
  onBaseUrlChange,
  model,
  onModelChange,
  apiKey,
  onApiKeyChange,
  credentialsStatus,
  resetNonce,
}: AiStepProps) {
  const baseUrlId = useId();
  const modelId = useId();
  const apiKeyId = useId();
  const apiKeyHintId = useId();
  const [showKey, setShowKey] = useState(false);
  const [testState, setTestState] = useState<AiTestState>({ status: 'idle', message: '' });
  const requestSeqRef = useRef(0);

  useEffect(() => {
    if (resetNonce === undefined) return;
    requestSeqRef.current += 1;
    setTestState({ status: 'idle', message: '' });
    setShowKey(false);
  }, [resetNonce]);

  useEffect(() => {
    return () => {
      requestSeqRef.current += 1;
    };
  }, []);

  const handlePresetSwitch = (next: AiPreset) => {
    requestSeqRef.current += 1;
    setTestState({ status: 'idle', message: '' });
    onPresetChange(next);
    if (next === 'deepseek') {
      if (!baseUrl.trim() || baseUrl.trim() === 'https://api.openai.com/v1') {
        onBaseUrlChange(DEFAULT_DEEPSEEK_BASE_URL);
      }
      if (!model.trim()) {
        onModelChange(DEFAULT_AI_MODEL);
      }
    }
  };

  const handleTestAi = async () => {
    const cleanedKey = stripBearerPrefix(apiKey);
    const seq = ++requestSeqRef.current;
    setTestState({ status: 'testing', message: '正在验证 AI 模型接口…' });
    try {
      const result = await testAiConnection({
        baseUrl: baseUrl.trim() || null,
        model: model.trim() || null,
        apiKey: cleanedKey || null,
      });
      if (seq !== requestSeqRef.current) return;
      if (result.ok) {
        setTestState({ status: 'ok', message: result.message || '连接正常' });
      } else {
        setTestState({
          status: 'error',
          message: redactSecretFromMessage(result.message || 'AI 连接测试失败', cleanedKey),
        });
      }
    } catch (err) {
      if (seq !== requestSeqRef.current) return;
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
          第 2 步：配置 AI 复盘模型（可选，跳过不阻塞使用）
        </h2>
        <p style={{ margin: '4px 0 0', fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
          用于评论 AI 洞察归纳与 5 模块爆款视频结构拆解；本地词频/提问规则分析无需密钥。
        </p>
      </div>

      <div className="sketch-chip-row" role="group" aria-label="AI 服务提供商预设">
        <button
          type="button"
          className="sketch-chip"
          aria-pressed={preset === 'deepseek'}
          onClick={() => handlePresetSwitch('deepseek')}
          data-testid="ai-preset-deepseek"
        >
          DeepSeek 官方
        </button>
        <button
          type="button"
          className="sketch-chip"
          aria-pressed={preset === 'openaiCompatible'}
          onClick={() => handlePresetSwitch('openaiCompatible')}
          data-testid="ai-preset-openai"
        >
          OpenAI-Compatible
        </button>
      </div>

      <div
        className="sketch-card sketch-card--subtle"
        style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}
      >
        <div className="sketch-field">
          <label htmlFor={baseUrlId} className="sketch-field-label">
            Base URL
          </label>
          <input
            id={baseUrlId}
            type="url"
            className="sketch-input sketch-mono"
            value={baseUrl}
            onChange={(e) => onBaseUrlChange(e.target.value)}
            placeholder={
              preset === 'deepseek'
                ? DEFAULT_DEEPSEEK_BASE_URL
                : 'https://api.openai.com/v1 或 http://localhost:11434/v1'
            }
          />
        </div>

        <div className="sketch-field">
          <label htmlFor={modelId} className="sketch-field-label">
            模型名称（Model）
          </label>
          <input
            id={modelId}
            type="text"
            className="sketch-input sketch-mono"
            value={model}
            onChange={(e) => onModelChange(e.target.value)}
            placeholder="deepseek-flash"
          />
          {preset === 'deepseek' ? (
            <div className="sketch-chip-row" style={{ marginTop: '4px' }}>
              {(['deepseek-flash', 'deepseek-chat'] as const).map((candidate) => (
                <button
                  key={candidate}
                  type="button"
                  className="sketch-chip"
                  aria-pressed={model.trim() === candidate}
                  onClick={() => onModelChange(candidate)}
                >
                  {candidate}
                </button>
              ))}
            </div>
          ) : null}
        </div>

        <div className="sketch-field">
          <label htmlFor={apiKeyId} className="sketch-field-label">
            API Key
          </label>
          <span id={apiKeyHintId} className="sketch-field-hint">
            自动剥离误粘贴的 &quot;Bearer &quot; 前缀
            {credentialsStatus?.ai.configured
              ? ` · 当前已配置（${credentialsStatus.ai.maskedPreview ?? '已隐藏'}），留空保留现有密钥`
              : ''}
          </span>
          <div style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
            <input
              id={apiKeyId}
              type={showKey ? 'text' : 'password'}
              className="sketch-input sketch-mono"
              value={apiKey}
              onChange={(e) => onApiKeyChange(e.target.value)}
              placeholder="sk-..."
              aria-describedby={apiKeyHintId}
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
              onClick={() => void handleTestAi()}
              disabled={!stripBearerPrefix(apiKey) && !credentialsStatus?.ai.configured}
              aria-busy={testState.status === 'testing'}
              data-testid="test-ai-btn"
            >
              {testState.status === 'testing' ? '测试中…' : '测试连接'}
            </SketchButton>
          </div>
        </div>

        {testState.status === 'ok' ? (
          <div
            className="sketch-feedback sketch-feedback--ok"
            role="status"
            data-testid="ai-test-feedback"
          >
            {testState.message}
          </div>
        ) : null}

        {testState.status === 'error' ? (
          <div
            className="sketch-feedback sketch-feedback--error"
            role="alert"
            data-testid="ai-test-feedback"
          >
            {testState.message}
          </div>
        ) : null}
      </div>
    </div>
  );
}
