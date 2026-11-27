import { useEffect, useMemo, useRef, useState } from 'react';
import {
  addBenchmarkAccount,
  refreshBenchmarks,
  resolveGatewayAccount,
  searchGatewayUsers,
  type AccountDto,
  type BenchmarkAccountDto,
  type GatewayCandidate,
  type PlatformBindingDto,
} from '../../api';
import {
  KeySetupPrompt,
  normalizePlatformName,
  PlatformLogo,
  SketchButton,
} from '../sketchbook';
import {
  BENCHMARK_ACCOUNT_LIMIT,
  BENCHMARK_ACCOUNT_PLATFORMS,
  inferBenchmarkPlatform,
  parseDirectBenchmarkAccount,
} from '../../domain/benchmark';

export interface BenchmarkAccountModalProps {
  open: boolean;
  onClose: () => void;
  existingBenchmarks: BenchmarkAccountDto[];
  ownAccounts: AccountDto[];
  ownBindings: Record<string, PlatformBindingDto>;
  gatewayConfigured: boolean;
  onAdded: (account: BenchmarkAccountDto) => void;
}

export function BenchmarkAccountModal({
  open,
  onClose,
  existingBenchmarks,
  ownAccounts,
  ownBindings,
  gatewayConfigured,
  onAdded,
}: BenchmarkAccountModalProps) {
  const dialogRef = useRef<HTMLDialogElement | null>(null);
  const wasOpenRef = useRef(false);
  const openRef = useRef(open);
  openRef.current = open;
  const requestSeqRef = useRef(0);
  const searchingRef = useRef(false);
  const submittingRef = useRef(false);

  const [selectedPlatform, setSelectedPlatform] = useState<string>('自动识别平台');
  const [queryInput, setQueryInput] = useState('');
  const [displayName, setDisplayName] = useState('');
  const displayNameRef = useRef(displayName);
  displayNameRef.current = displayName;
  const [candidates, setCandidates] = useState<GatewayCandidate[]>([]);
  const [selectedIdx, setSelectedIdx] = useState(0);
  const [searching, setSearching] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  useEffect(() => {
    const justOpened = open && !wasOpenRef.current;
    const justClosed = !open && wasOpenRef.current;
    wasOpenRef.current = open;
    if (justClosed) {
      requestSeqRef.current += 1;
      searchingRef.current = false;
      submittingRef.current = false;
      setSearching(false);
      setSubmitting(false);
      return;
    }
    if (!justOpened) return;
    requestSeqRef.current += 1;
    searchingRef.current = false;
    submittingRef.current = false;
    setSelectedPlatform('自动识别平台');
    setQueryInput('');
    setDisplayName('');
    setCandidates([]);
    setSelectedIdx(0);
    setSearching(false);
    setSubmitting(false);
    setErrorMsg(null);
  }, [open]);

  useEffect(() => {
    const dialog = dialogRef.current;
    if (!dialog) return;
    if (open) {
      if (!dialog.open) {
        if (typeof dialog.showModal === 'function') {
          dialog.showModal();
        } else {
          dialog.setAttribute('open', '');
        }
      }
    } else if (dialog.open) {
      if (typeof dialog.close === 'function') {
        dialog.close();
      } else {
        dialog.removeAttribute('open');
      }
    }
  }, [open]);

  const directParsed = useMemo(
    () => parseDirectBenchmarkAccount(queryInput, selectedPlatform),
    [queryInput, selectedPlatform],
  );

  const inferredPlatform = useMemo(() => {
    if (selectedPlatform !== '自动识别平台') return selectedPlatform;
    return directParsed?.platform ?? inferBenchmarkPlatform(queryInput);
  }, [selectedPlatform, directParsed, queryInput]);

  const checkGuards = (platform: string, binding: string): string | null => {
    const normPlat = normalizePlatformName(platform);
    const isOwn = ownAccounts.some((acc) => {
      const b = ownBindings[acc.id];
      return (
        b &&
        normalizePlatformName(b.platform) === normPlat &&
        b.id.trim() === binding.trim()
      );
    });
    if (isOwn) {
      return '这是你自己的账号，不用加成对标。';
    }
    const isDup = existingBenchmarks.some(
      (b) =>
        normalizePlatformName(b.platform) === normPlat &&
        b.binding.trim() === binding.trim(),
    );
    if (isDup) {
      return '该对标博主已在列表中。';
    }
    if (existingBenchmarks.length >= BENCHMARK_ACCOUNT_LIMIT) {
      return `对标账号最多 ${BENCHMARK_ACCOUNT_LIMIT} 个。`;
    }
    return null;
  };

  const handleResolveGateway = async () => {
    if (searchingRef.current || searching) return;
    const clean = queryInput.trim();
    if (!clean) {
      setErrorMsg('请输入博主主页链接、UID 或昵称。');
      return;
    }
    const plat = inferredPlatform;
    if (!plat) {
      setErrorMsg('请先选择一个平台，再查询博主。');
      return;
    }
    const seq = ++requestSeqRef.current;
    searchingRef.current = true;
    setSearching(true);
    setErrorMsg(null);
    setCandidates([]);
    try {
      let list = await resolveGatewayAccount(plat, clean);
      if (seq !== requestSeqRef.current || !openRef.current) return;
      if (list.length === 0) {
        list = await searchGatewayUsers(plat, clean);
        if (seq !== requestSeqRef.current || !openRef.current) return;
      }
      if (list.length === 0) {
        setErrorMsg('没有找到匹配的博主，请检查主页链接或换个关键词。');
      } else {
        setCandidates(list);
        setSelectedIdx(0);
        if (!displayNameRef.current.trim()) {
          setDisplayName(list[0].name);
        }
      }
    } catch (err) {
      if (seq !== requestSeqRef.current || !openRef.current) return;
      setErrorMsg(err instanceof Error ? err.message : String(err));
    } finally {
      if (seq === requestSeqRef.current) {
        searchingRef.current = false;
        setSearching(false);
      }
    }
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (submittingRef.current || submitting) return;
    setErrorMsg(null);

    const chosen = candidates[selectedIdx] ?? null;
    const targetPlatform =
      directParsed?.platform ?? inferredPlatform ?? null;
    const targetBinding = directParsed?.binding ?? chosen?.id ?? null;
    const targetName =
      displayName.trim() || chosen?.name?.trim() || targetBinding || '';
    const targetUrl = directParsed?.url ?? chosen?.profileUrl ?? null;

    if (!targetPlatform || !targetBinding) {
      setErrorMsg('请粘贴完整主页链接（支持免网络直解），或先点击「识别/搜索」。');
      return;
    }

    const guardErr = checkGuards(targetPlatform, targetBinding);
    if (guardErr) {
      setErrorMsg(guardErr);
      return;
    }

    submittingRef.current = true;
    setSubmitting(true);
    try {
      const created = await addBenchmarkAccount({
        platform: targetPlatform,
        binding: targetBinding,
        name: targetName,
        url: targetUrl,
      });
      onAdded(created);
      onClose();
      if (gatewayConfigured) {
        void refreshBenchmarks([created.id]).catch(() => {});
      }
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err));
    } finally {
      submittingRef.current = false;
      setSubmitting(false);
    }
  };

  return (
    <dialog
      ref={dialogRef}
      className="sketch-dialog"
      role="dialog"
      aria-modal="true"
      onCancel={(e) => {
        e.preventDefault();
        if (!submitting) onClose();
      }}
      data-testid="benchmark-account-modal"
    >
      <form onSubmit={(e) => void handleSubmit(e)}>
        <div className="sketch-dialog-header">
          <div>
            <h2 className="sketch-dialog-title">添加对标博主</h2>
            <p className="sketch-dialog-subtitle">
              贴主页链接可免网络直解，或通过数据网关搜索（最多 {BENCHMARK_ACCOUNT_LIMIT} 位）
            </p>
          </div>
          <SketchButton
            variant="quiet"
            size="sm"
            disabled={submitting}
            onClick={onClose}
          >
            关闭
          </SketchButton>
        </div>

        <div className="sketch-dialog-body sketch-scrollable">
          {!gatewayConfigured ? (
            <KeySetupPrompt
              kind="gateway"
              variant="inline"
              description="未配网关密钥时仍可直接粘贴规范主页链接/UID 添加，配置后支持短链识别与自动刷新。"
              testId="benchmark-modal-gateway-prompt"
            />
          ) : null}

          {errorMsg ? (
            <div className="sketch-feedback sketch-feedback--error" role="alert" data-testid="benchmark-account-error">
              {errorMsg}
            </div>
          ) : null}

          <div className="sketch-field">
            <label className="sketch-field-label" htmlFor="benchmark-account-platform">
              平台
            </label>
            <select
              id="benchmark-account-platform"
              className="sketch-select"
              value={selectedPlatform}
              onChange={(e) => {
                requestSeqRef.current += 1;
                searchingRef.current = false;
                setSearching(false);
                setSelectedPlatform(e.target.value);
                setCandidates([]);
                setSelectedIdx(0);
              }}
              data-testid="benchmark-account-platform-select"
            >
              <option value="自动识别平台">自动识别平台</option>
              {BENCHMARK_ACCOUNT_PLATFORMS.map((p) => (
                <option key={p} value={p}>
                  {p}
                </option>
              ))}
            </select>
          </div>

          <div className="sketch-field">
            <label className="sketch-field-label" htmlFor="benchmark-account-input">
              主页链接 / UID / 昵称
            </label>
            <div className="wb-toolbar-row">
              <input
                id="benchmark-account-input"
                type="text"
                className="sketch-input"
                style={{ flex: '1 1 260px' }}
                placeholder="例如：https://space.bilibili.com/12345 或 @博主昵称"
                value={queryInput}
                onChange={(e) => {
                  requestSeqRef.current += 1;
                  searchingRef.current = false;
                  setSearching(false);
                  setQueryInput(e.target.value);
                  setCandidates([]);
                  setSelectedIdx(0);
                }}
                data-testid="benchmark-account-input"
              />
              <SketchButton
                variant="quiet"
                size="sm"
                disabled={searching || !gatewayConfigured || !queryInput.trim()}
                onClick={() => void handleResolveGateway()}
                data-testid="benchmark-account-resolve-btn"
              >
                {searching ? '查询中…' : '识别 / 搜索'}
              </SketchButton>
            </div>
            {directParsed ? (
              <span className="sketch-field-hint" data-testid="benchmark-direct-parsed-hint">
                已本地识别：{directParsed.platform} · {directParsed.binding}
              </span>
            ) : inferredPlatform ? (
              <span className="sketch-field-hint">识别平台：{inferredPlatform}</span>
            ) : null}
          </div>

          {candidates.length > 0 ? (
            <div className="sketch-field">
              <span className="sketch-field-label">查询候选</span>
              <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                {candidates.map((cand, idx) => (
                  <button
                    key={cand.id}
                    type="button"
                    className="sketch-candidate-card"
                    style={{
                      width: '100%',
                      textAlign: 'left',
                      borderColor:
                        idx === selectedIdx
                          ? 'var(--sketch-ink-strong-border)'
                          : 'var(--sketch-ink-border)',
                    }}
                    onClick={() => {
                      setSelectedIdx(idx);
                      setDisplayName(cand.name);
                    }}
                    data-testid={`benchmark-candidate-${cand.id}`}
                  >
                    <span style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
                      <PlatformLogo platform={inferredPlatform ?? 'B站'} size={18} />
                      <span>
                        <strong>{cand.name}</strong>
                        <span style={{ display: 'block', fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
                          {cand.handle} · ID: {cand.id}
                        </span>
                      </span>
                    </span>
                    <span className="sketch-badge sketch-badge--muted">
                      {idx === selectedIdx ? '已选' : '选择'}
                    </span>
                  </button>
                ))}
              </div>
            </div>
          ) : null}

          <div className="sketch-field">
            <label className="sketch-field-label" htmlFor="benchmark-account-name">
              备注名称（可选，默认使用识别昵称）
            </label>
            <input
              id="benchmark-account-name"
              type="text"
              className="sketch-input"
              placeholder="便于在列表里辨认的对标博主称呼"
              value={displayName}
              onChange={(e) => setDisplayName(e.target.value)}
              data-testid="benchmark-account-name-input"
            />
          </div>
        </div>

        <div className="sketch-dialog-footer">
          <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
            已添加 {existingBenchmarks.length} / {BENCHMARK_ACCOUNT_LIMIT}
          </span>
          <div className="wb-inline-actions">
            <SketchButton variant="quiet" disabled={submitting} onClick={onClose}>
              取消
            </SketchButton>
            <SketchButton
              type="submit"
              variant="primaryInk"
              disabled={submitting}
              data-testid="benchmark-account-submit"
            >
              {submitting ? '添加中…' : '确认添加'}
            </SketchButton>
          </div>
        </div>
      </form>
    </dialog>
  );
}
