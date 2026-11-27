import { useState } from 'react';
import { listBackups, openLocalDirectory, type BackupInfo } from '../../api';
import { useNavigation } from '../../state/navigation';
import { useWorkspace } from '../../state/workspace';
import { SketchButton } from '../sketchbook';

function isRecoveryMessage(msg: string): boolean {
  return (
    msg.includes('已从备份') ||
    msg.includes('恢复') ||
    msg.includes('备份') ||
    msg.includes('警告')
  );
}

export function StartupDiagnosticBanner() {
  const { snapshot, safeDataDir, error, refreshSnapshot } = useWorkspace();
  const { navigateTo } = useNavigation();

  const [dismissedRevision, setDismissedRevision] = useState<number | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [backupsPreview, setBackupsPreview] = useState<BackupInfo[] | null>(null);

  if (error) {
    return (
      <div
        className="sketch-banner sketch-banner--warning"
        role="alert"
        data-testid="ipc-error-banner"
      >
        <div className="sketch-banner-body">
          <p className="sketch-banner-title">工作区加载失败</p>
          <p className="sketch-banner-desc">{error}</p>
        </div>
        <div className="sketch-banner-actions">
          <SketchButton variant="primaryInk" size="sm" onClick={() => void refreshSnapshot()}>
            重试加载
          </SketchButton>
        </div>
      </div>
    );
  }

  if (!snapshot) {
    return null;
  }

  const backupsDir =
    safeDataDir?.backupsDir ??
    `${(safeDataDir?.rootDir ?? snapshot.safeDataDir).replace(/\/+$/, '')}/backups`;

  const handleOpenBackupDir = async () => {
    setActionError(null);
    try {
      await openLocalDirectory(backupsDir);
    } catch (err) {
      setActionError(err instanceof Error ? err.message : String(err));
    }
  };

  if (!snapshot.startupStatus.ready) {
    return (
      <div
        className="sketch-banner sketch-banner--warning"
        role="alert"
        data-testid="startup-error-banner"
      >
        <div className="sketch-banner-body">
          <p className="sketch-banner-title">
            工作区启动诊断：当前以只读降级模式运行（不会覆盖磁盘数据）
          </p>
          <p className="sketch-banner-desc">
            原因：{snapshot.startupStatus.startupError || '未知启动错误'} · 安全数据目录：
            <span className="sketch-mono">{safeDataDir?.rootDir ?? snapshot.safeDataDir}</span>
          </p>
          {actionError ? (
            <p className="sketch-banner-desc" style={{ color: 'var(--sketch-negative-red)' }}>
              打开目录失败：{actionError}
            </p>
          ) : null}
        </div>
        <div className="sketch-banner-actions">
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={() => void handleOpenBackupDir()}
            data-testid="open-backup-dir-btn"
          >
            打开备份目录
          </SketchButton>
          <SketchButton
            variant="primaryInk"
            size="sm"
            onClick={() => void refreshSnapshot()}
            data-testid="retry-startup-btn"
          >
            重试加载
          </SketchButton>
        </div>
      </div>
    );
  }

  const warningText =
    snapshot.lastPersistWarning ||
    (isRecoveryMessage(snapshot.statusMessage) ? snapshot.statusMessage : null);

  if (!warningText || dismissedRevision === snapshot.revision) {
    return null;
  }

  const handleCheckBackups = async () => {
    setActionError(null);
    try {
      const list = await listBackups();
      setBackupsPreview(list);
    } catch (err) {
      setActionError(err instanceof Error ? err.message : String(err));
    }
  };

  return (
    <div
      className="sketch-banner sketch-banner--warning"
      role="status"
      data-testid="persist-warning-banner"
    >
      <div className="sketch-banner-body">
        <p className="sketch-banner-title">数据持久化提醒</p>
        <p className="sketch-banner-desc">
          {warningText}
          {backupsPreview !== null
            ? ` · 当前可用备份 ${backupsPreview.length} 份`
            : ''}
        </p>
        {actionError ? (
          <p className="sketch-banner-desc" style={{ color: 'var(--sketch-negative-red)' }}>
            {actionError}
          </p>
        ) : null}
      </div>
      <div className="sketch-banner-actions">
        <SketchButton
          variant="quiet"
          size="sm"
          onClick={() => void handleCheckBackups()}
          data-testid="check-backups-btn"
        >
          检查备份
        </SketchButton>
        <SketchButton
          variant="primaryInk"
          size="sm"
          onClick={() => navigateTo({ tab: 'settings', settingsSection: 'advanced' })}
          data-testid="goto-backup-restore-btn"
        >
          备份与恢复…
        </SketchButton>
        <SketchButton
          variant="inline"
          size="sm"
          onClick={() => setDismissedRevision(snapshot.revision)}
        >
          关闭
        </SketchButton>
      </div>
    </div>
  );
}
