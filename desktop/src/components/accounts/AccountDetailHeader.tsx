import { useEffect, useState } from 'react';
import {
  deleteAccount,
  openExternalUrl,
  refreshAccountData,
  setAccountEnabled,
  subscribeRefreshProgress,
  type AccountDto,
  type GatewayRefreshProgressEvent,
  type PlatformBindingDto,
} from '../../api';
import { useAccountUndo } from '../../state/accountUndo';
import {
  KeySetupPrompt,
  PlatformLogo,
  SketchButton,
  SketchCard,
  normalizePlatformName,
} from '../sketchbook';

const API_SUPPORTED_PLATFORMS = new Set([
  'B站',
  '小红书',
  '抖音',
  '视频号',
  'YouTube',
  'TikTok',
]);

export interface AccountDetailHeaderProps {
  account: AccountDto;
  binding?: PlatformBindingDto;
  gatewayConfigured: boolean;
  onEdit: () => void;
  onConnect: () => void;
  onUpdated: () => Promise<void>;
  onDeleted: () => Promise<void>;
}

export function AccountDetailHeader({
  account,
  binding,
  gatewayConfigured,
  onEdit,
  onConnect,
  onUpdated,
  onDeleted,
}: AccountDetailHeaderProps) {
  const { registerDeletedAccount } = useAccountUndo();
  const [avatarFailed, setAvatarFailed] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [progress, setProgress] = useState<GatewayRefreshProgressEvent | null>(null);
  const [statusNote, setStatusNote] = useState<string | null>(null);
  const [warningNote, setWarningNote] = useState<string | null>(null);
  const [errorNote, setErrorNote] = useState<string | null>(null);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [busyToggle, setBusyToggle] = useState(false);

  useEffect(() => {
    setAvatarFailed(false);
    setStatusNote(null);
    setWarningNote(null);
    setErrorNote(null);
    setConfirmDelete(false);
    setProgress(null);
  }, [account.id]);

  const normalizedPlatform = normalizePlatformName(account.platform);
  const isApiPlatform = API_SUPPORTED_PLATFORMS.has(normalizedPlatform);
  const isBound = Boolean(binding);
  const showAvatar = Boolean(account.avatarUrl) && !avatarFailed;

  const handleRefreshSingle = async () => {
    if (refreshing || !isApiPlatform || !isBound) return;
    setRefreshing(true);
    setStatusNote(null);
    setWarningNote(null);
    setErrorNote(null);
    setProgress(null);

    let unlisten: (() => void) | undefined;
    try {
      unlisten = await subscribeRefreshProgress((ev) => {
        if (ev.accountId === account.id) {
          setProgress(ev);
        }
      });
      const res = await refreshAccountData(account.id);
      if (res.warning) {
        setWarningNote(res.warning);
      }
      setStatusNote(
        `同步完成：保留 ${res.worksKept} 条作品${res.followers !== null ? ` · 当前粉丝 ${res.followers}` : ''}`,
      );
      await onUpdated();
    } catch (err) {
      setErrorNote(err instanceof Error ? err.message : String(err));
    } finally {
      unlisten?.();
      setRefreshing(false);
      setProgress(null);
    }
  };

  const handleToggleEnabled = async () => {
    setBusyToggle(true);
    setErrorNote(null);
    try {
      await setAccountEnabled(account.id, !account.enabled);
      await onUpdated();
    } catch (err) {
      setErrorNote(err instanceof Error ? err.message : String(err));
    } finally {
      setBusyToggle(false);
    }
  };

  const handleDelete = async () => {
    setBusyToggle(true);
    setErrorNote(null);
    try {
      const res = await deleteAccount(account.id);
      setConfirmDelete(false);
      registerDeletedAccount({
        undoId: res.undoId,
        displayName: res.displayName,
        accountId: account.id,
        brand: account.brand,
      });
      await onDeleted();
    } catch (err) {
      setErrorNote(err instanceof Error ? err.message : String(err));
    } finally {
      setBusyToggle(false);
    }
  };

  return (
    <SketchCard
      variant="raised"
      style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}
      data-testid="account-detail-header"
    >
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'flex-start',
          justifyContent: 'space-between',
          gap: '12px',
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: '12px', minWidth: 0 }}>
          <PlatformLogo platform={account.platform} size={28} />
          {showAvatar ? (
            <div className="sketch-avatar-badge">
              <img
                src={account.avatarUrl!}
                alt={account.displayName}
                onError={() => setAvatarFailed(true)}
              />
            </div>
          ) : null}
          <div style={{ minWidth: 0 }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: '8px', flexWrap: 'wrap' }}>
              <h2 style={{ margin: 0, fontSize: '16px', fontWeight: 700 }}>
                {normalizedPlatform} · {account.displayName}
              </h2>
              <span
                className={`sketch-badge ${account.enabled ? 'sketch-badge--ok' : 'sketch-badge--muted'}`}
                data-testid="account-enabled-badge"
              >
                {account.enabled ? '已启用' : '已停用'}
              </span>
              {isBound ? (
                <span className="sketch-badge sketch-badge--muted" data-testid="account-bound-badge">
                  已绑定 ({binding?.id})
                </span>
              ) : null}
            </div>

            <div style={{ fontSize: '12px', color: 'var(--sketch-ink-muted)', marginTop: '3px' }}>
              品牌：{account.brand}
              {account.notes ? ` · ${account.notes}` : ''}
              {account.url ? (
                <>
                  {' · '}
                  <button
                    type="button"
                    className="sketch-btn sketch-btn--inline sketch-btn--sm"
                    style={{ padding: '0 4px', minHeight: '26px', minWidth: '24px', fontSize: '12px' }}
                    onClick={() =>
                      void openExternalUrl(account.url).catch((err) =>
                        setErrorNote(err instanceof Error ? err.message : String(err)),
                      )
                    }
                  >
                    打开主页 ↗
                  </button>
                </>
              ) : null}
            </div>
          </div>
        </div>

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '6px', alignItems: 'center' }}>
          {isApiPlatform && isBound ? (
            <SketchButton
              variant="primaryInk"
              size="sm"
              onClick={() => void handleRefreshSingle()}
              disabled={refreshing || !gatewayConfigured}
              data-testid="account-refresh-btn"
            >
              {refreshing ? '刷新中…' : '刷新数据'}
            </SketchButton>
          ) : (
            <SketchButton
              variant="primaryInk"
              size="sm"
              onClick={onConnect}
              data-testid="account-connect-btn"
            >
              {normalizedPlatform === '视频号' ? '绑定 / 扫码…' : '连接主页…'}
            </SketchButton>
          )}
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={onEdit}
            data-testid="account-edit-btn"
          >
            编辑
          </SketchButton>
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={() => void handleToggleEnabled()}
            disabled={busyToggle}
            data-testid="account-toggle-enabled-btn"
          >
            {account.enabled ? '停用' : '启用'}
          </SketchButton>

          {confirmDelete ? (
            <div style={{ display: 'inline-flex', alignItems: 'center', gap: '6px' }}>
              <SketchButton
                variant="primaryInk"
                size="sm"
                onClick={() => void handleDelete()}
                disabled={busyToggle}
                data-testid="account-confirm-delete-btn"
              >
                确认删除
              </SketchButton>
              <SketchButton
                variant="quiet"
                size="sm"
                onClick={() => setConfirmDelete(false)}
              >
                取消
              </SketchButton>
            </div>
          ) : (
            <SketchButton
              variant="quiet"
              size="sm"
              onClick={() => setConfirmDelete(true)}
              data-testid="account-delete-btn"
            >
              删除平台…
            </SketchButton>
          )}
        </div>
      </div>

      {isApiPlatform && isBound && !gatewayConfigured ? (
        <KeySetupPrompt
          kind="gateway"
          variant="inline"
          description="配置 Monid 或 TikHub 密钥后即可拉取最新粉丝与作品："
        />
      ) : null}

      {progress ? (
        <div className="sketch-feedback sketch-feedback--ok" role="status">
          {progress.message} ({progress.done}/{progress.total})
        </div>
      ) : null}

      {warningNote ? (
        <div className="sketch-conflict-alert" role="status">
          {warningNote}
        </div>
      ) : null}

      {statusNote ? (
        <div className="sketch-feedback sketch-feedback--ok" role="status">
          {statusNote}
        </div>
      ) : null}

      {errorNote ? (
        <div className="sketch-feedback sketch-feedback--error" role="alert">
          {errorNote}
          {!gatewayConfigured ? (
            <div style={{ marginTop: '6px' }}>
              <KeySetupPrompt kind="gateway" variant="inline" />
            </div>
          ) : null}
        </div>
      ) : null}
    </SketchCard>
  );
}
