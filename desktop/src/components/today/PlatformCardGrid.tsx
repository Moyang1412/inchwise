import { useState } from 'react';
import type { PlatformBindingDto } from '../../api';
import {
  formatMonthDay,
  formatUpdateTimeLabel,
  type PlatformTrendSeries,
  type PublishedWorkItem,
} from '../../domain/followerTrends';
import type { NavigationTarget } from '../../state/navigation';
import {
  DeltaBadge,
  PlatformLogo,
  SketchButton,
  SketchCard,
  TabularNumber,
} from '../sketchbook';
import { PlatformPeekPopover } from './PlatformPeekPopover';

export interface PlatformCardGridProps {
  seriesList: PlatformTrendSeries[];
  hiddenPlatforms: string[];
  todayDay: string;
  periodDays: 7 | 30 | 90;
  works: PublishedWorkItem[];
  bindings: Record<string, PlatformBindingDto>;
  pinnedPlatform: string | null;
  onPinPlatform: (platform: string | null) => void;
  onHoverPlatform: (platform: string | null) => void;
  onHidePlatform: (platform: string) => void;
  onShowAllHidden: () => void;
  onNavigate: (target: NavigationTarget) => void;
  onAfterRefresh?: () => Promise<void>;
}

export function PlatformCardGrid({
  seriesList,
  hiddenPlatforms,
  todayDay,
  periodDays,
  works,
  bindings,
  pinnedPlatform,
  onPinPlatform,
  onHoverPlatform,
  onHidePlatform,
  onShowAllHidden,
  onNavigate,
  onAfterRefresh,
}: PlatformCardGridProps) {
  const [peekPlatform, setPeekPlatform] = useState<string | null>(null);

  const peekSeries = peekPlatform
    ? seriesList.find((s) => s.platform === peekPlatform) ?? null
    : null;

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
      <div className="sketch-platform-grid" data-testid="today-platform-grid">
        {seriesList.map((series) => {
          const isSelected =
            peekPlatform === series.platform || pinnedPlatform === series.platform;
          const periodDeltaVal =
            series.periodDelta ?? series.rangeGain?.value ?? null;
          const periodPrefix =
            series.periodDelta !== null
              ? `${periodDays}天 `
              : series.rangeGain
                ? `自${formatMonthDay(series.rangeGain.fromDay)} `
                : `${periodDays}天 `;
          const topAccounts = series.accounts.slice(0, 3);
          const extraCount = Math.max(0, series.accounts.length - 3);

          const togglePeek = () => {
            setPeekPlatform((prev) =>
              prev === series.platform ? null : series.platform,
            );
            onPinPlatform(
              pinnedPlatform === series.platform ? null : series.platform,
            );
          };

          return (
            <SketchCard
              key={series.platform}
              variant="raised"
              selected={isSelected}
              interactive
              className="sketch-platform-card"
              onMouseEnter={() => onHoverPlatform(series.platform)}
              onMouseLeave={() => onHoverPlatform(null)}
            >
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  gap: '6px',
                }}
              >
                <button
                  type="button"
                  style={{
                    border: 0,
                    background: 'transparent',
                    padding: 0,
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: '6px',
                    minWidth: '24px',
                    minHeight: '26px',
                  }}
                  onClick={togglePeek}
                  data-testid={`platform-card-${series.platform}`}
                >
                  <PlatformLogo platform={series.platform} size={16} />
                  <strong style={{ fontSize: '13px' }}>{series.platform}</strong>
                </button>
                <div style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
                  <span style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)' }}>
                    {formatUpdateTimeLabel(series.latestCapturedAt, todayDay)}
                  </span>
                  <button
                    type="button"
                    className="sketch-btn sketch-btn--inline sketch-btn--sm"
                    style={{ padding: '0 4px', minHeight: '26px', minWidth: '24px', fontSize: '11px' }}
                    aria-label={`隐藏 ${series.platform}`}
                    data-testid={`hide-platform-${series.platform}`}
                    onClick={() => {
                      if (peekPlatform === series.platform) setPeekPlatform(null);
                      if (pinnedPlatform === series.platform) onPinPlatform(null);
                      onHidePlatform(series.platform);
                    }}
                  >
                    隐藏
                  </button>
                </div>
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
                onClick={togglePeek}
              >
                <div style={{ fontSize: '20px', fontWeight: 700, lineHeight: 1.2 }}>
                  <TabularNumber value={series.currentFollowers} format="integer" />
                </div>

                <div style={{ display: 'flex', flexWrap: 'wrap', gap: '6px', alignItems: 'center' }}>
                  <DeltaBadge
                    delta={periodDeltaVal}
                    prefix={periodPrefix}
                    variant="hatched"
                  />
                  {series.todayDelta !== null ? (
                    <DeltaBadge
                      delta={series.todayDelta}
                      prefix="今天 "
                      variant="inline"
                    />
                  ) : null}
                </div>

                <div className="sketch-platform-card-accounts" style={{ width: '100%' }}>
                  {topAccounts.map((accSum) => (
                    <div
                      key={accSum.account.id}
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        gap: '6px',
                        fontSize: '11px',
                      }}
                    >
                      <span
                        title={accSum.account.displayName}
                        style={{
                          overflow: 'hidden',
                          textOverflow: 'ellipsis',
                          whiteSpace: 'nowrap',
                          color: 'var(--sketch-ink-muted)',
                        }}
                      >
                        {accSum.account.displayName}
                      </span>
                      <span className="tabular-nums" style={{ flexShrink: 0 }}>
                        <TabularNumber value={accSum.latestFollowers} format="compact" />
                        {accSum.isLagging && accSum.latestDate ? (
                          <span
                            style={{
                              marginLeft: '4px',
                              color: 'var(--sketch-warning-amber)',
                            }}
                          >
                            {formatMonthDay(accSum.latestDate)}
                          </span>
                        ) : null}
                      </span>
                    </div>
                  ))}
                  {extraCount > 0 ? (
                    <div style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)' }}>
                      还有 {extraCount} 个账号
                    </div>
                  ) : null}
                </div>
              </button>
            </SketchCard>
          );
        })}
      </div>

      {peekSeries ? (
        <PlatformPeekPopover
          series={peekSeries}
          works={works}
          bindings={bindings}
          onClose={() => {
            setPeekPlatform(null);
            onPinPlatform(null);
          }}
          onHidePlatform={onHidePlatform}
          onNavigate={onNavigate}
          onAfterRefresh={onAfterRefresh}
        />
      ) : null}

      {hiddenPlatforms.length > 0 ? (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            flexWrap: 'wrap',
            gap: '8px',
            fontSize: '12px',
            color: 'var(--sketch-ink-muted)',
          }}
          data-testid="hidden-platforms-bar"
        >
          <span>已在今天隐藏：{hiddenPlatforms.join('、')}</span>
          <SketchButton
            variant="inline"
            size="sm"
            onClick={onShowAllHidden}
            data-testid="show-all-platforms-btn"
          >
            全部显示
          </SketchButton>
        </div>
      ) : null}
    </div>
  );
}
