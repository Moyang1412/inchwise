import { useMemo } from 'react';
import {
  formatCompactNumber,
  LineArtEmptyState,
  PlatformLogo,
  SketchButton,
  SketchCard,
} from '../sketchbook';
import {
  computeReviewPace,
  formatDayGroupTitle,
  formatWorkTimeHHmm,
  type ReviewPerformanceFilter,
  type ReviewWorkItem,
} from '../../domain/workReview';

export interface ReviewListPanelProps {
  brandWorks: ReviewWorkItem[];
  filteredWorks: ReviewWorkItem[];
  allWorks: ReviewWorkItem[];
  selectedWorkId: string | null;
  todayDay: string;
  onlyPending: boolean;
  onToggleOnlyPending: (next: boolean) => void;
  availableBrands: string[];
  brandFilter: string | null;
  onBrandFilterChange: (brand: string | null) => void;
  availablePlatforms: string[];
  platformFilter: string | null;
  onPlatformFilterChange: (platform: string | null) => void;
  performanceFilter: ReviewPerformanceFilter;
  onPerformanceFilterChange: (tier: ReviewPerformanceFilter) => void;
  searchQuery: string;
  onSearchQueryChange: (q: string) => void;
  onClearFilters: () => void;
  onSelectWork: (work: ReviewWorkItem) => void;
  onOpenPatterns: () => void;
  onOpenWeeklyReport: () => void;
  onGotoAccounts: () => void;
  recentlyCompletedId: string | null;
  allCompletedNow: boolean;
}

export function ReviewListPanel({
  brandWorks,
  filteredWorks,
  allWorks,
  selectedWorkId,
  todayDay,
  onlyPending,
  onToggleOnlyPending,
  availableBrands,
  brandFilter,
  onBrandFilterChange,
  availablePlatforms,
  platformFilter,
  onPlatformFilterChange,
  performanceFilter,
  onPerformanceFilterChange,
  searchQuery,
  onSearchQueryChange,
  onClearFilters,
  onSelectWork,
  onOpenPatterns,
  onOpenWeeklyReport,
  onGotoAccounts,
  recentlyCompletedId,
  allCompletedNow,
}: ReviewListPanelProps) {
  const reviewedCount = useMemo(
    () => brandWorks.filter((w) => w.hasReview).length,
    [brandWorks],
  );
  const totalCount = brandWorks.length;
  const remainingCount = Math.max(0, totalCount - reviewedCount);
  const fraction = totalCount > 0 ? reviewedCount / totalCount : 0;

  const groupedByDay = useMemo(() => {
    const groups: Array<{ dayKey: string; label: string; items: ReviewWorkItem[] }> = [];
    const indexMap = new Map<string, number>();
    for (const item of filteredWorks) {
      const key = item.publishedDay ?? 'unknown';
      const idx = indexMap.get(key);
      if (idx === undefined) {
        indexMap.set(key, groups.length);
        groups.push({
          dayKey: key,
          label: formatDayGroupTitle(item.publishedDay, todayDay),
          items: [item],
        });
      } else {
        groups[idx].items.push(item);
      }
    }
    return groups;
  }, [filteredWorks, todayDay]);

  const hasActiveFilters =
    Boolean(platformFilter) ||
    performanceFilter !== 'all' ||
    Boolean(searchQuery.trim());

  return (
    <aside className="wb-sidebar-panel" aria-label="作品复盘列表">
      <SketchCard variant="raised" className="wb-sidebar-panel">
        <div className="wb-toolbar-row">
          <strong className="tabular-nums" data-testid="review-progress-title">
            {totalCount > 0 ? `已复盘 ${reviewedCount} / ${totalCount}` : '复盘'}
          </strong>
          <div className="wb-inline-actions">
            <SketchButton
              variant="inline"
              size="sm"
              onClick={onOpenPatterns}
              data-testid="review-open-patterns"
            >
              看规律
            </SketchButton>
            <SketchButton
              variant="inline"
              size="sm"
              onClick={onOpenWeeklyReport}
              data-testid="review-open-weekly"
            >
              周报
            </SketchButton>
          </div>
        </div>

        {totalCount > 0 ? (
          <>
            <div className="wb-toolbar-row" style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
              <span className="tabular-nums">
                {remainingCount > 0 ? `还剩 ${remainingCount} 条` : '全部写完了 🎉'}
              </span>
              <span className="tabular-nums">{Math.round(fraction * 100)}%</span>
            </div>
            <div
              className="sketch-progress-track"
              style={{ height: 6 }}
              role="progressbar"
              aria-valuenow={reviewedCount}
              aria-valuemin={0}
              aria-valuemax={totalCount}
            >
              <div
                className="sketch-progress-fill"
                style={{ width: `${Math.round(fraction * 100)}%` }}
              />
            </div>
            {allCompletedNow ? (
              <div className="wb-celebrate-banner" data-testid="review-all-complete-banner">
                本批作品全部复盘完成 🎉 下一条继续保持！
              </div>
            ) : null}
          </>
        ) : null}

        <div className="sketch-segmented-group" role="group" aria-label="复盘状态筛选">
          <button
            type="button"
            className="sketch-segmented-btn"
            aria-pressed={!onlyPending}
            onClick={() => onToggleOnlyPending(false)}
            data-testid="review-tab-all"
          >
            全部
          </button>
          <button
            type="button"
            className="sketch-segmented-btn tabular-nums"
            aria-pressed={onlyPending}
            onClick={() => onToggleOnlyPending(true)}
            data-testid="review-tab-pending"
          >
            待复盘 {remainingCount}
          </button>
        </div>

        <div className="wb-filter-stack">
          <div className="wb-filter-row">
            {availableBrands.length >= 2 ? (
              <select
                className="sketch-select"
                aria-label="按品牌筛选"
                value={brandFilter ?? ''}
                onChange={(e) => onBrandFilterChange(e.target.value || null)}
                data-testid="review-filter-brand"
              >
                <option value="">全部账号</option>
                {availableBrands.map((b) => (
                  <option key={b} value={b}>
                    {b}
                  </option>
                ))}
              </select>
            ) : null}
            <select
              className="sketch-select"
              aria-label="按平台筛选"
              value={platformFilter ?? ''}
              onChange={(e) => onPlatformFilterChange(e.target.value || null)}
              data-testid="review-filter-platform"
            >
              <option value="">全部平台</option>
              {availablePlatforms.map((p) => (
                <option key={p} value={p}>
                  {p}
                </option>
              ))}
            </select>
            <select
              className="sketch-select"
              aria-label="按表现档位筛选"
              value={performanceFilter}
              onChange={(e) =>
                onPerformanceFilterChange(e.target.value as ReviewPerformanceFilter)
              }
              data-testid="review-filter-performance"
            >
              <option value="all">全部表现</option>
              <option value="outperform">跑赢平常 ↑</option>
              <option value="underperform">低迷待诊 ↓</option>
            </select>
          </div>
          <input
            type="search"
            className="sketch-input"
            placeholder="搜索标题、作者或平台…"
            value={searchQuery}
            onChange={(e) => onSearchQueryChange(e.target.value)}
            aria-label="搜索作品"
            data-testid="review-search-input"
          />
        </div>
      </SketchCard>

      {allWorks.length === 0 ? (
        <SketchCard variant="raised">
          <LineArtEmptyState
            art="works"
            title="还没有可复盘的作品"
            subtitle="连接账号、取一次作品后，发过的视频会列在这里。"
            action={{
              label: '去账号连接平台',
              onClick: onGotoAccounts,
              prominent: true,
            }}
          />
        </SketchCard>
      ) : filteredWorks.length === 0 ? (
        onlyPending && remainingCount === 0 && !hasActiveFilters ? (
          <SketchCard variant="raised">
            <LineArtEmptyState
              art="allDone"
              title="全部复盘完成"
              subtitle="这些视频都复盘过了。下一条发出来，记得回来写两句。"
            />
          </SketchCard>
        ) : (
          <SketchCard variant="raised">
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8, alignItems: 'flex-start' }}>
              <p style={{ margin: 0, fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}>
                当前筛选下没有匹配的视频。
              </p>
              <SketchButton
                variant="quiet"
                size="sm"
                onClick={onClearFilters}
                data-testid="review-clear-filters"
              >
                清除筛选
              </SketchButton>
            </div>
          </SketchCard>
        )
      ) : (
        <div className="wb-list-scroll sketch-scrollable" data-testid="review-work-list">
          {groupedByDay.map((group) => (
            <div key={group.dayKey} style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
              <div className="wb-day-group-label">{group.label}</div>
              {group.items.map((work) => {
                const isSelected = work.id === selectedWorkId;
                const timeText = formatWorkTimeHHmm(work.publishedAt);
                const pace = computeReviewPace(work, allWorks);
                const rightMetric =
                  work.basisValue !== null
                    ? work.basis === '赞'
                      ? `${formatCompactNumber(work.basisValue)} 赞`
                      : formatCompactNumber(work.basisValue)
                    : '—';

                return (
                  <button
                    key={work.id}
                    type="button"
                    className="wb-list-row"
                    data-selected={isSelected ? 'true' : 'false'}
                    data-testid={`review-row-${work.rawWorkId}`}
                    onClick={() => onSelectWork(work)}
                  >
                    <span
                      className="wb-review-mark"
                      data-done={work.hasReview ? 'true' : 'false'}
                      data-celebrate={recentlyCompletedId === work.id ? 'true' : 'false'}
                      aria-label={work.hasReview ? '已复盘' : '未复盘'}
                    >
                      {work.hasReview ? '✓' : ''}
                    </span>
                    <div className="wb-list-row-body">
                      <span className="wb-list-row-title">{work.title}</span>
                      <div className="wb-list-row-sub">
                        <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4, minWidth: 0 }}>
                          {timeText ? <span className="tabular-nums">{timeText}</span> : null}
                          <PlatformLogo platform={work.platform} size={13} />
                          <span>{work.platform}</span>
                          <span>· {work.brand}</span>
                        </span>
                        <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4, flexShrink: 0 }}>
                          <span className="tabular-nums">{rightMetric}</span>
                          {pace ? (
                            <span
                              className="wb-pace-pill tabular-nums"
                              data-tone={pace.tone > 0 ? 'up' : 'down'}
                            >
                              {pace.label}
                            </span>
                          ) : null}
                        </span>
                      </div>
                    </div>
                  </button>
                );
              })}
            </div>
          ))}
        </div>
      )}
    </aside>
  );
}
