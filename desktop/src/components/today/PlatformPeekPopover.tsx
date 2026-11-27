import { useEffect, useState } from 'react';
import {
  openExternalUrl,
  refreshAccountData,
  type PlatformBindingDto,
} from '../../api';
import {
  formatMonthDay,
  type AccountTrendSummary,
  type PlatformTrendSeries,
  type PublishedWorkItem,
} from '../../domain/followerTrends';
import type { NavigationTarget } from '../../state/navigation';
import {
  DeltaBadge,
  PlatformLogo,
  SketchButton,
  TabularNumber,
  formatCompactNumber,
  getPlatformChartColor,
} from '../sketchbook';

export interface PlatformPeekPopoverProps {
  series: PlatformTrendSeries;
  works: PublishedWorkItem[];
  bindings: Record<string, PlatformBindingDto>;
  onClose: () => void;
  onHidePlatform: (platform: string) => void;
  onNavigate: (target: NavigationTarget) => void;
  onAfterRefresh?: () => Promise<void>;
}

function MiniSparkline({
  points,
  color,
}: {
  points: Array<number | null>;
  color: string;
}) {
  const valid = points.filter((v): v is number => v !== null);
  if (valid.length < 2) {
    return (
      <div style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)' }}>
        近 30 天暂无足够快照绘制曲线
      </div>
    );
  }
  const w = 180;
  const h = 36;
  const min = Math.min(...valid);
  const max = Math.max(...valid);
  const span = Math.max(1, max - min);
  const coords = points
    .map((v, idx) => {
      if (v === null) return null;
      const x = (idx / Math.max(1, points.length - 1)) * (w - 8) + 4;
      const y = h - 4 - ((v - min) / span) * (h - 8);
      return `${x.toFixed(1)},${y.toFixed(1)}`;
    })
    .filter((c): c is string => c !== null);

  return (
    <svg
      width={w}
      height={h}
      viewBox={`0 0 ${w} ${h}`}
      aria-hidden="true"
      style={{ display: 'block', width: '100%', height: '36px' }}
    >
      <polyline
        fill="none"
        stroke={color}
        strokeWidth="1.75"
        strokeLinecap="round"
        strokeLinejoin="round"
        points={coords.join(' ')}
      />
    </svg>
  );
}

export function PlatformPeekPopover({
  series,
  works,
  bindings,
  onClose,
  onHidePlatform,
  onNavigate,
  onAfterRefresh,
}: PlatformPeekPopoverProps) {
  const [failedAvatars, setFailedAvatars] = useState<Set<string>>(() => new Set());
  const [refreshingId, setRefreshingId] = useState<string | null>(null);
  const [refreshErr, setRefreshErr] = useState<string | null>(null);
  const [linkErr, setLinkErr] = useState<string | null>(null);

  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        onClose();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [onClose]);

  const visibleAccounts = series.accounts.slice(0, 4);
  const overflowCount = Math.max(0, series.accounts.length - 4);
  const platColor = getPlatformChartColor(series.platform);

  const handlePullAccount = async (summary: AccountTrendSummary) => {
    setRefreshErr(null);
    setRefreshingId(summary.account.id);
    try {
      await refreshAccountData(summary.account.id);
      if (onAfterRefresh) await onAfterRefresh();
    } catch (err) {
      setRefreshErr(err instanceof Error ? err.message : String(err));
    } finally {
      setRefreshingId(null);
    }
  };

  const handleOpenProfile = async (url: string) => {
    setLinkErr(null);
    try {
      await openExternalUrl(url);
    } catch (err) {
      setLinkErr(err instanceof Error ? err.message : String(err));
    }
  };

  return (
    <div
      className="sketch-peek-popover"
      role="region"
      aria-label={`${series.platform} 平台详情`}
      data-testid={`platform-peek-${series.platform}`}
    >
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: '12px',
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
          <PlatformLogo platform={series.platform} size={22} />
          <div>
            <div style={{ fontWeight: 700, fontSize: '15px' }}>
              {series.platform} · {series.accounts.length} 个账号
            </div>
            <div style={{ fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
              合计粉丝{' '}
              <strong style={{ color: 'var(--sketch-ink)' }}>
                <TabularNumber value={series.currentFollowers} format="integer" />
              </strong>
            </div>
          </div>
        </div>
        <div style={{ display: 'flex', gap: '8px' }}>
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={() => {
              onHidePlatform(series.platform);
              onClose();
            }}
            data-testid={`peek-hide-${series.platform}`}
          >
            在今天隐藏
          </SketchButton>
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={onClose}
            data-testid="peek-close-btn"
          >
            收起
          </SketchButton>
        </div>
      </div>

      {refreshErr ? (
        <div className="sketch-feedback sketch-feedback--error" role="alert">
          {refreshErr}
        </div>
      ) : null}
      {linkErr ? (
        <div className="sketch-feedback sketch-feedback--error" role="alert">
          {linkErr}
        </div>
      ) : null}

      <div className="sketch-peek-grid">
        {visibleAccounts.map((summary) => {
          const acc = summary.account;
          const accWorks = works
            .filter((w) => w.accountId === acc.id)
            .slice(0, 3);
          const sharePct =
            series.accounts.length > 1 &&
            series.currentFollowers &&
            series.currentFollowers > 0 &&
            summary.latestFollowers !== null
              ? Math.round((summary.latestFollowers / series.currentFollowers) * 100)
              : null;
          const isBound = Boolean(bindings[acc.id]);
          const showAvatar =
            Boolean(acc.avatarUrl) && !failedAvatars.has(acc.id);

          return (
            <div key={acc.id} className="sketch-peek-account-card">
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                <div className="sketch-avatar-badge" aria-hidden="true">
                  {showAvatar ? (
                    <img
                      src={acc.avatarUrl!}
                      alt={acc.displayName}
                      onError={() =>
                        setFailedAvatars((prev) => new Set(prev).add(acc.id))
                      }
                    />
                  ) : (
                    <span>{acc.displayName.slice(0, 1).toUpperCase()}</span>
                  )}
                </div>
                <div style={{ minWidth: 0, flex: 1 }}>
                  <div
                    style={{
                      fontWeight: 600,
                      fontSize: '13px',
                      whiteSpace: 'nowrap',
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                    }}
                  >
                    {acc.displayName}
                    {sharePct !== null ? (
                      <span
                        style={{
                          marginLeft: '6px',
                          fontSize: '11px',
                          fontWeight: 400,
                          color: 'var(--sketch-ink-muted)',
                        }}
                      >
                        {sharePct}%
                      </span>
                    ) : null}
                  </div>
                  <div style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)' }}>
                    {acc.brand}
                    {summary.isLagging && summary.latestDate
                      ? ` · 数至 ${formatMonthDay(summary.latestDate)}`
                      : ''}
                  </div>
                </div>
              </div>

              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  gap: '8px',
                }}
              >
                <span style={{ fontSize: '18px', fontWeight: 700 }}>
                  <TabularNumber value={summary.latestFollowers} format="integer" />
                </span>
                <div style={{ display: 'flex', gap: '4px', flexWrap: 'wrap' }}>
                  <DeltaBadge delta={summary.todayDelta} prefix="今天 " variant="pill" />
                  <DeltaBadge
                    delta={summary.periodDelta}
                    prefix="区间 "
                    variant="pill"
                  />
                </div>
              </div>

              <MiniSparkline points={summary.sparkline30} color={platColor} />

              {accWorks.length > 0 ? (
                <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
                  {accWorks.map((w) => (
                    <button
                      key={w.id}
                      type="button"
                      className="sketch-btn sketch-btn--inline sketch-btn--sm"
                      style={{
                        justifyContent: 'space-between',
                        width: '100%',
                        padding: '2px 4px',
                        color: 'var(--sketch-ink)',
                      }}
                      onClick={() =>
                        onNavigate({
                          tab: 'review',
                          selectedAccountId: acc.id,
                          selectedWorkId: w.id,
                        })
                      }
                    >
                      <span
                        style={{
                          overflow: 'hidden',
                          textOverflow: 'ellipsis',
                          whiteSpace: 'nowrap',
                        }}
                      >
                        {w.title}
                      </span>
                      <span
                        className="tabular-nums"
                        style={{ color: 'var(--sketch-ink-muted)', fontSize: '11px' }}
                      >
                        {w.views !== null
                          ? `${formatCompactNumber(w.views)} 播`
                          : w.likes !== null
                            ? `${formatCompactNumber(w.likes)} 赞`
                            : '—'}
                      </span>
                    </button>
                  ))}
                </div>
              ) : isBound ? (
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => void handlePullAccount(summary)}
                  disabled={refreshingId === acc.id}
                >
                  {refreshingId === acc.id ? '拉取中…' : '拉取数据'}
                </SketchButton>
              ) : null}

              <div style={{ display: 'flex', gap: '6px', marginTop: 'auto' }}>
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() =>
                    onNavigate({
                      tab: 'accounts',
                      selectedBrand: acc.brand,
                      selectedAccountId: acc.id,
                    })
                  }
                  data-testid={`peek-goto-account-${acc.id}`}
                >
                  在账号页查看
                </SketchButton>
                {acc.url ? (
                  <SketchButton
                    variant="inline"
                    size="sm"
                    onClick={() => void handleOpenProfile(acc.url)}
                  >
                    打开主页 ↗
                  </SketchButton>
                ) : null}
              </div>
            </div>
          );
        })}
      </div>

      {overflowCount > 0 ? (
        <div style={{ fontSize: '12px', color: 'var(--sketch-ink-muted)' }}>
          还有 {overflowCount} 个账号，可在「账号」页查看全部。
        </div>
      ) : null}
    </div>
  );
}
