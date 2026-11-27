import { useState } from 'react';
import {
  renameBrand,
  type AccountDto,
  type AccountSnapshotDto,
} from '../../api';
import {
  addDaysToCivilDay,
  getLocalTodayDay,
} from '../../domain/followerTrends';
import {
  DeltaBadge,
  PlatformLogo,
  SketchButton,
  SketchCard,
  TabularNumber,
} from '../sketchbook';

export interface BrandAccountTreeProps {
  accounts: AccountDto[];
  snapshots: AccountSnapshotDto[];
  selectedBrand: string | null;
  selectedAccountId: string | null;
  onSelectBrand: (brand: string) => void;
  onBrandRenamed: (oldBrand: string, newBrand: string) => Promise<void>;
  onOpenCreate: (brand?: string | null) => void;
  onOpenCsvImport: () => void;
}

export function BrandAccountTree({
  accounts,
  snapshots,
  selectedBrand,
  onSelectBrand,
  onBrandRenamed,
  onOpenCreate,
  onOpenCsvImport,
}: BrandAccountTreeProps) {
  const [renamingBrand, setRenamingBrand] = useState<string | null>(null);
  const [renameDraft, setRenameDraft] = useState('');
  const [renameErr, setRenameErr] = useState<string | null>(null);
  const [savingRename, setSavingRename] = useState(false);

  const today = getLocalTodayDay();
  const yesterday = addDaysToCivilDay(today, -1);

  // Preserve first-appearance brand order
  const brandOrder: string[] = [];
  const seen = new Set<string>();
  for (const acc of accounts) {
    const b = acc.brand.trim();
    if (b && !seen.has(b)) {
      seen.add(b);
      brandOrder.push(b);
    }
  }

  // Latest active snapshot per account + yesterday snapshot
  const latestMap = new Map<string, AccountSnapshotDto>();
  const yesterdayMap = new Map<string, AccountSnapshotDto>();
  for (const snap of snapshots) {
    if (snap.status !== 'active') continue;
    const prevLatest = latestMap.get(snap.accountId);
    if (
      !prevLatest ||
      snap.date > prevLatest.date ||
      (snap.date === prevLatest.date && snap.capturedAt > prevLatest.capturedAt)
    ) {
      latestMap.set(snap.accountId, snap);
    }
    if (snap.date === yesterday) {
      const prevY = yesterdayMap.get(snap.accountId);
      if (!prevY || snap.capturedAt > prevY.capturedAt) {
        yesterdayMap.set(snap.accountId, snap);
      }
    }
  }

  const startRename = (brand: string) => {
    setRenamingBrand(brand);
    setRenameDraft(brand);
    setRenameErr(null);
  };

  const commitRename = async (fromBrand: string) => {
    const trimmed = renameDraft.trim();
    if (!trimmed) {
      setRenameErr('品牌名称不能为空。');
      return;
    }
    if (trimmed === fromBrand) {
      setRenamingBrand(null);
      setRenameErr(null);
      return;
    }
    setSavingRename(true);
    setRenameErr(null);
    try {
      await renameBrand(fromBrand, trimmed);
      setRenamingBrand(null);
      await onBrandRenamed(fromBrand, trimmed);
    } catch (err) {
      setRenameErr(err instanceof Error ? err.message : String(err));
    } finally {
      setSavingRename(false);
    }
  };

  return (
    <aside className="sketch-brand-sidebar" aria-label="品牌账号树" data-testid="brand-account-tree">
      <div style={{ display: 'flex', gap: '6px', flexWrap: 'wrap' }}>
        <SketchButton
          variant="primaryInk"
          size="sm"
          onClick={() => onOpenCreate(selectedBrand)}
          data-testid="accounts-create-btn"
        >
          + 新增账号…
        </SketchButton>
        <SketchButton
          variant="quiet"
          size="sm"
          onClick={onOpenCsvImport}
          disabled={accounts.length === 0}
          data-testid="accounts-open-csv-btn"
        >
          导入 CSV…
        </SketchButton>
      </div>

      {brandOrder.map((brand) => {
        const brandAccs = accounts.filter((a) => a.brand.trim() === brand);
        const enabledAccs = brandAccs.filter((a) => a.enabled);
        let totalFollowers = 0;
        let hasFollowers = false;
        let todayDeltaSum = 0;
        let hasTodayDelta = false;

        for (const acc of enabledAccs) {
          const latest = latestMap.get(acc.id);
          if (latest) {
            hasFollowers = true;
            totalFollowers += latest.followers;
            if (latest.date === today) {
              const ySnap = yesterdayMap.get(acc.id);
              if (ySnap) {
                todayDeltaSum += latest.followers - ySnap.followers;
                hasTodayDelta = true;
              }
            }
          }
        }

        const isSelected = selectedBrand === brand;
        const isEditing = renamingBrand === brand;

        return (
          <SketchCard
            key={brand}
            variant="raised"
            selected={isSelected}
            interactive={!isEditing}
            style={{ padding: '12px', display: 'flex', flexDirection: 'column', gap: '8px' }}
          >
            <div style={{ display: 'flex', alignItems: 'flex-start', justifyContent: 'space-between', gap: '6px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', minWidth: 0, flex: 1 }}>
                <div className="sketch-avatar-badge" style={{ width: '26px', height: '26px', fontSize: '12px' }}>
                  {brand.slice(0, 1).toUpperCase()}
                </div>
                {isEditing ? (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: '4px', flex: 1 }}>
                    <input
                      type="text"
                      className="sketch-input"
                      style={{ minHeight: '28px', padding: '2px 6px' }}
                      value={renameDraft}
                      onChange={(e) => setRenameDraft(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === 'Enter') {
                          e.preventDefault();
                          void commitRename(brand);
                        } else if (e.key === 'Escape') {
                          e.preventDefault();
                          setRenamingBrand(null);
                          setRenameErr(null);
                        }
                      }}
                      aria-label={`重命名品牌 ${brand}`}
                      autoFocus
                      data-testid="rename-brand-input"
                    />
                    <div style={{ display: 'flex', gap: '4px' }}>
                      <SketchButton
                        variant="primaryInk"
                        size="sm"
                        onClick={() => void commitRename(brand)}
                        disabled={savingRename}
                        data-testid="rename-brand-save-btn"
                      >
                        保存
                      </SketchButton>
                      <SketchButton
                        variant="quiet"
                        size="sm"
                        onClick={() => {
                          setRenamingBrand(null);
                          setRenameErr(null);
                        }}
                      >
                        取消
                      </SketchButton>
                    </div>
                    {renameErr ? (
                      <div
                        style={{ fontSize: '11px', color: 'var(--sketch-negative-red)' }}
                        role="alert"
                        data-testid="rename-brand-error"
                      >
                        {renameErr}
                      </div>
                    ) : null}
                  </div>
                ) : (
                  <button
                    type="button"
                    style={{
                      border: 0,
                      background: 'transparent',
                      padding: 0,
                      textAlign: 'left',
                      minWidth: 0,
                      minHeight: '26px',
                      flex: 1,
                    }}
                    onClick={() => onSelectBrand(brand)}
                    data-testid={`brand-tree-item-${brand}`}
                  >
                    <strong
                      style={{
                        display: 'block',
                        fontSize: '13px',
                        whiteSpace: 'nowrap',
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                      }}
                    >
                      {brand}
                    </strong>
                  </button>
                )}
              </div>

              {!isEditing ? (
                <button
                  type="button"
                  className="sketch-btn sketch-btn--inline sketch-btn--sm"
                  style={{ fontSize: '11px', padding: '0 4px', minHeight: '26px', minWidth: '24px' }}
                  onClick={() => startRename(brand)}
                  data-testid={`rename-brand-btn-${brand}`}
                >
                  重命名
                </button>
              ) : null}
            </div>

            <button
              type="button"
              style={{
                border: 0,
                background: 'transparent',
                padding: 0,
                textAlign: 'left',
                display: 'flex',
                flexDirection: 'column',
                gap: '6px',
                width: '100%',
              }}
              onClick={() => {
                if (!isEditing) onSelectBrand(brand);
              }}
            >
              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '6px', width: '100%' }}>
                <span style={{ fontSize: '15px', fontWeight: 700 }}>
                  <TabularNumber value={hasFollowers ? totalFollowers : null} format="compact" />
                </span>
                {hasTodayDelta ? (
                  <DeltaBadge delta={todayDeltaSum} prefix="今 " variant="pill" />
                ) : null}
              </div>

              <div style={{ display: 'flex', flexWrap: 'wrap', gap: '4px' }}>
                {brandAccs.map((acc) => (
                  <span
                    key={acc.id}
                    title={
                      acc.enabled
                        ? `${acc.platform} · ${acc.displayName}`
                        : `${acc.platform} · ${acc.displayName} (已停用)`
                    }
                    style={{
                      display: 'inline-flex',
                      opacity: acc.enabled ? 1 : 0.35,
                    }}
                    data-disabled={acc.enabled ? 'false' : 'true'}
                  >
                    <PlatformLogo platform={acc.platform} size={15} />
                  </span>
                ))}
              </div>
            </button>
          </SketchCard>
        );
      })}
    </aside>
  );
}
