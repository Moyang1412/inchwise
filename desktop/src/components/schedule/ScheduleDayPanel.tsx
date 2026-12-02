import { useEffect, useState, type ReactNode } from 'react';
import {
  formatCompactNumber,
  LineArtEmptyState,
  PlatformLogo,
  SketchButton,
} from '../sketchbook';
import {
  formatSelectedDayHeading,
  formatShortMonthDay,
  type CalendarDayEntry,
  type CalendarDaySummary,
  type CalendarScheduledItem,
  type UnscheduledBenchmarkIdea,
} from '../../domain/publishCalendar';

export interface ScheduleDayPanelProps {
  daySummary: CalendarDaySummary;
  todayDay: string;
  unscheduledIdeas?: UnscheduledBenchmarkIdea[];
  resizer?: ReactNode;
  onSelectDay: (day: string) => void;
  onCreateOnDay: (day: string) => void;
  onScheduleBenchmarkIdea?: (videoId: string, day: string) => void;
  onOpenPublishedInReview: (accountId: string, workId: string) => void;
  onEditSchedule: (entry: CalendarScheduledItem) => void;
  onDeleteSchedule: (scheduleId: string) => Promise<void>;
}

export function ScheduleDayPanel({
  daySummary,
  todayDay,
  unscheduledIdeas = [],
  resizer,
  onSelectDay,
  onCreateOnDay,
  onScheduleBenchmarkIdea,
  onOpenPublishedInReview,
  onEditSchedule,
  onDeleteSchedule,
}: ScheduleDayPanelProps) {
  const [confirmDeleteId, setConfirmDeleteId] = useState<string | null>(null);
  const [deleting, setDeleting] = useState(false);
  const [deleteError, setDeleteError] = useState<string | null>(null);
  const [failedThumbs, setFailedThumbs] = useState<Set<string>>(() => new Set());
  const [ideaPoolOpen, setIdeaPoolOpen] = useState(true);

  useEffect(() => {
    setConfirmDeleteId(null);
    setDeleteError(null);
    setFailedThumbs(new Set());
  }, [daySummary.day]);

  const heading = formatSelectedDayHeading(daySummary.day, todayDay);
  const isFuture = daySummary.day > todayDay;

  let metaText: string;
  if (daySummary.entries.length === 0) {
    metaText = isFuture ? '这天还没排期' : '这天没有发布';
  } else {
    const parts: string[] = [];
    const total = daySummary.entries.length;
    parts.push(
      daySummary.scheduledCount > 0 && daySummary.publishedCount > 0
        ? `${total} 条（已排 ${daySummary.scheduledCount} 条）`
        : `${total} 条`,
    );
    if (daySummary.totalPlays > 0) {
      parts.push(`播放 ${formatCompactNumber(daySummary.totalPlays)}`);
    }
    if (daySummary.followerDelta !== null) {
      const sign = daySummary.followerDelta >= 0 ? '+' : '';
      parts.push(`粉丝 ${sign}${formatCompactNumber(daySummary.followerDelta)}`);
    }
    metaText = parts.join(' · ');
  }

  const handleConfirmDelete = async (scheduleId: string) => {
    setDeleting(true);
    setDeleteError(null);
    try {
      await onDeleteSchedule(scheduleId);
      setConfirmDeleteId(null);
    } catch (err) {
      setDeleteError(err instanceof Error ? err.message : String(err));
    } finally {
      setDeleting(false);
    }
  };

  const isDenseDay = daySummary.entries.length > 3;

  const renderEntry = (entry: CalendarDayEntry) => {
    if (entry.kind === 'published') {
      const metric =
        entry.views !== null
          ? `▶ ${formatCompactNumber(entry.views)}`
          : entry.likes !== null
            ? `${formatCompactNumber(entry.likes)} 赞`
            : '已发布';
      const showThumb =
        Boolean(entry.coverUrl) &&
        !entry.coverUrl?.startsWith('data:image/svg+xml') &&
        !failedThumbs.has(entry.id);
      return (
        <button
          key={entry.id}
          type="button"
          className="wb-schedule-entry-card wb-schedule-entry-card--compact"
          data-kind="published"
          data-testid={`day-published-${entry.workId}`}
          title={entry.title}
          onClick={() => onOpenPublishedInReview(entry.accountId, entry.workId)}
          style={{ textAlign: 'left', width: '100%' }}
        >
          {showThumb ? (
            <span className="wb-entry-thumb" aria-hidden="true">
              <img
                src={entry.coverUrl!}
                alt=""
                referrerPolicy="no-referrer"
                onError={() => setFailedThumbs((prev) => new Set(prev).add(entry.id))}
              />
            </span>
          ) : null}
          <span className="wb-schedule-entry-body">
            <span className="wb-schedule-entry-meta">
              <span style={{ display: 'inline-flex', alignItems: 'center', gap: 5, minWidth: 0 }}>
                <PlatformLogo platform={entry.platform} size={13} />
                <span className="wb-schedule-entry-plat">
                  {entry.platform} · {entry.brand}
                </span>
              </span>
              <span className="wb-schedule-entry-right tabular-nums">
                <span>{metric}</span>
                <span className="wb-schedule-entry-chevron" aria-hidden="true">
                  ›
                </span>
              </span>
            </span>
            <strong
              className={
                isDenseDay
                  ? 'wb-schedule-entry-title wb-line-clamp-1'
                  : 'wb-schedule-entry-title wb-line-clamp-2'
              }
            >
              {entry.title}
            </strong>
          </span>
        </button>
      );
    }

    const isConfirming = confirmDeleteId === entry.scheduleId;
    return (
      <div
        key={entry.id}
        className="wb-schedule-entry-card"
        data-kind="scheduled"
        data-testid={`day-scheduled-${entry.scheduleId}`}
        title={entry.title}
      >
        <div className="wb-toolbar-row">
          <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
            <PlatformLogo platform={entry.platform} size={14} />
            <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
              {entry.platform} · {entry.brand}
            </span>
          </span>
          <span className="sketch-badge sketch-badge--muted">{entry.status}</span>
        </div>

        <strong className="wb-schedule-entry-title wb-line-clamp-2">{entry.title}</strong>

        {Object.keys(entry.reconciledWorks).length > 0 ? (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: 6,
              fontSize: '11px',
              color: 'var(--sketch-positive-green)',
            }}
            data-testid={`schedule-reconciled-pill-${entry.scheduleId}`}
          >
            <span>
              ✓ 已核销 {Object.keys(entry.reconciledWorks).length} 平台（原排{' '}
              {formatShortMonthDay(entry.schedule.scheduledDay)}）
            </span>
            <button
              type="button"
              className="sketch-btn sketch-btn--inline sketch-btn--sm"
              style={{ padding: 0, minHeight: 18, fontSize: 11 }}
              onClick={() => onEditSchedule(entry)}
            >
              管理关联
            </button>
          </div>
        ) : null}

        {isConfirming ? (
          <div
            className="sketch-feedback sketch-feedback--error"
            style={{ display: 'flex', flexDirection: 'column', gap: 6 }}
          >
            <span>删除排期「{entry.title}」？删除后不会影响已发布的视频记录。</span>
            <div className="wb-inline-actions">
              <SketchButton
                variant="primaryInk"
                size="sm"
                disabled={deleting}
                onClick={() => void handleConfirmDelete(entry.scheduleId)}
                data-testid={`confirm-delete-schedule-${entry.scheduleId}`}
              >
                {deleting ? '删除中…' : '确认删除'}
              </SketchButton>
              <SketchButton
                variant="quiet"
                size="sm"
                disabled={deleting}
                onClick={() => setConfirmDeleteId(null)}
              >
                取消
              </SketchButton>
            </div>
          </div>
        ) : (
          <div className="wb-inline-actions">
            <SketchButton
              variant="quiet"
              size="sm"
              onClick={() => onEditSchedule(entry)}
              data-testid={`edit-schedule-${entry.scheduleId}`}
            >
              编辑
            </SketchButton>
            <SketchButton
              variant="inline"
              size="sm"
              onClick={() => {
                setDeleteError(null);
                setConfirmDeleteId(entry.scheduleId);
              }}
              data-testid={`delete-schedule-${entry.scheduleId}`}
            >
              删除
            </SketchButton>
          </div>
        )}
      </div>
    );
  };

  return (
    <aside
      className="wb-schedule-day-pane"
      aria-label="当日排期详情"
      data-testid="schedule-day-panel"
    >
      {resizer}
      <div className="wb-schedule-day-head">
        <h2
          style={{ margin: 0, fontSize: '15px', fontWeight: 600 }}
          data-testid="schedule-day-heading"
        >
          {heading}
        </h2>
        <p
          className="tabular-nums"
          style={{ margin: '3px 0 0', fontSize: '12px', color: 'var(--sketch-ink-muted)' }}
          data-testid="schedule-day-meta"
        >
          {metaText}
        </p>
      </div>

      <div className="wb-schedule-day-scroll sketch-scrollable">
        {deleteError ? (
          <div
            className="sketch-feedback sketch-feedback--error"
            role="alert"
            data-testid="schedule-delete-error"
          >
            {deleteError}
          </div>
        ) : null}

        {daySummary.entries.length > 0 ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            {daySummary.entries.map(renderEntry)}
            <SketchButton
              variant="quiet"
              size="sm"
              fullWidth
              onClick={() => onCreateOnDay(daySummary.day)}
              data-testid="schedule-day-add-btn"
            >
              + 在此日新建排期
            </SketchButton>
          </div>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
            <LineArtEmptyState
              art="day"
              title={isFuture ? '这一天还没有排期' : '这一天没有发布记录'}
              subtitle="点下面按钮记录发布计划，也可从月历拖拽排期卡片改期。"
              action={{
                label: '在此日新建排期',
                onClick: () => onCreateOnDay(daySummary.day),
                prominent: true,
              }}
            />

            {daySummary.nearestPrevDay || daySummary.nearestNextDay ? (
              <div className="wb-toolbar-row">
                {daySummary.nearestPrevDay ? (
                  <SketchButton
                    variant="quiet"
                    size="sm"
                    onClick={() => onSelectDay(daySummary.nearestPrevDay!)}
                    data-testid="schedule-jump-prev-day"
                  >
                    ← 上一次 {formatShortMonthDay(daySummary.nearestPrevDay)}
                  </SketchButton>
                ) : (
                  <span />
                )}
                {daySummary.nearestNextDay ? (
                  <SketchButton
                    variant="quiet"
                    size="sm"
                    onClick={() => onSelectDay(daySummary.nearestNextDay!)}
                    data-testid="schedule-jump-next-day"
                  >
                    下一次 {formatShortMonthDay(daySummary.nearestNextDay)} →
                  </SketchButton>
                ) : null}
              </div>
            ) : null}
          </div>
        )}

        {unscheduledIdeas.length > 0 ? (
          <section
            className="wb-idea-pool"
            aria-label="已拆解待排对标选题"
            data-testid="schedule-idea-pool"
          >
            <button
              type="button"
              className="wb-idea-pool-toggle"
              aria-expanded={ideaPoolOpen}
              onClick={() => setIdeaPoolOpen((v) => !v)}
              data-testid="schedule-idea-pool-toggle"
            >
              <span>已拆解待排选题 ({unscheduledIdeas.length})</span>
              <span aria-hidden="true">{ideaPoolOpen ? '▾' : '▸'}</span>
            </button>
            {ideaPoolOpen ? (
              <div className="wb-idea-pool-list">
                {unscheduledIdeas.map((idea) => (
                  <div
                    key={idea.videoId}
                    className="wb-idea-card"
                    draggable
                    onDragStart={(e) => {
                      try {
                        e.dataTransfer.setData('text/plain', `bench:${idea.videoId}`);
                        e.dataTransfer.effectAllowed = 'copyMove';
                      } catch {
                        // ignore in jsdom
                      }
                    }}
                    title="拖到左侧任意日期格排期，或点击右侧「排入当天」"
                    data-testid={`schedule-idea-card-${idea.videoId}`}
                  >
                    <div className="wb-idea-card-head">
                      <span style={{ display: 'inline-flex', alignItems: 'center', gap: 5, minWidth: 0 }}>
                        <PlatformLogo platform={idea.platform} size={13} />
                        <strong className="wb-idea-card-title">{idea.title}</strong>
                      </span>
                      <SketchButton
                        variant="inline"
                        size="sm"
                        onClick={() => onScheduleBenchmarkIdea?.(idea.videoId, daySummary.day)}
                        data-testid={`schedule-idea-quick-add-${idea.videoId}`}
                      >
                        排入当天
                      </SketchButton>
                    </div>
                    {idea.excerpt ? (
                      <div className="wb-idea-card-excerpt">{idea.excerpt}</div>
                    ) : null}
                  </div>
                ))}
              </div>
            ) : null}
          </section>
        ) : null}
      </div>
    </aside>
  );
}
