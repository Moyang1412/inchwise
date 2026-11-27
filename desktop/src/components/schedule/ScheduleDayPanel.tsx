import { useEffect, useState } from 'react';
import {
  formatCompactNumber,
  LineArtEmptyState,
  PlatformLogo,
  SketchButton,
  SketchCard,
} from '../sketchbook';
import {
  formatSelectedDayHeading,
  formatShortMonthDay,
  type CalendarDayEntry,
  type CalendarDaySummary,
  type CalendarScheduledItem,
} from '../../domain/publishCalendar';

export interface ScheduleDayPanelProps {
  daySummary: CalendarDaySummary;
  todayDay: string;
  onSelectDay: (day: string) => void;
  onCreateOnDay: (day: string) => void;
  onOpenPublishedInReview: (accountId: string, workId: string) => void;
  onEditSchedule: (entry: CalendarScheduledItem) => void;
  onDeleteSchedule: (scheduleId: string) => Promise<void>;
}

export function ScheduleDayPanel({
  daySummary,
  todayDay,
  onSelectDay,
  onCreateOnDay,
  onOpenPublishedInReview,
  onEditSchedule,
  onDeleteSchedule,
}: ScheduleDayPanelProps) {
  const [confirmDeleteId, setConfirmDeleteId] = useState<string | null>(null);
  const [deleting, setDeleting] = useState(false);
  const [deleteError, setDeleteError] = useState<string | null>(null);

  useEffect(() => {
    setConfirmDeleteId(null);
    setDeleteError(null);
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

  const renderEntry = (entry: CalendarDayEntry) => {
    if (entry.kind === 'published') {
      const metric =
        entry.views !== null
          ? `播放 ${formatCompactNumber(entry.views)}`
          : entry.likes !== null
            ? `${formatCompactNumber(entry.likes)} 赞`
            : '已发布';
      return (
        <button
          key={entry.id}
          type="button"
          className="wb-schedule-entry-card"
          data-kind="published"
          data-testid={`day-published-${entry.workId}`}
          onClick={() => onOpenPublishedInReview(entry.accountId, entry.workId)}
          style={{ textAlign: 'left', width: '100%' }}
        >
          <div className="wb-toolbar-row">
            <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6, minWidth: 0 }}>
              <PlatformLogo platform={entry.platform} size={14} />
              <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
                {entry.platform} · {entry.brand}
              </span>
            </span>
            <span className="sketch-badge sketch-badge--ok tabular-nums">{metric}</span>
          </div>
          <strong style={{ fontSize: 'var(--text-body)' }}>{entry.title}</strong>
          <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
            点击去复盘 →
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

        <strong style={{ fontSize: 'var(--text-body)' }}>{entry.title}</strong>

        {isConfirming ? (
          <div className="sketch-feedback sketch-feedback--error" style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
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
    <aside className="wb-detail-panel" aria-label="当日排期详情" data-testid="schedule-day-panel">
      <SketchCard variant="raised">
        <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <div>
            <h2
              style={{ margin: 0, fontSize: 'var(--text-page-title)', fontWeight: 700 }}
              data-testid="schedule-day-heading"
            >
              {heading}
            </h2>
            <p
              className="tabular-nums"
              style={{ margin: '4px 0 0', fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}
              data-testid="schedule-day-meta"
            >
              {metaText}
            </p>
          </div>

          {deleteError ? (
            <div className="sketch-feedback sketch-feedback--error" role="alert" data-testid="schedule-delete-error">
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
                subtitle="点下面按钮记录发布计划，发出后会自动对账。"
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
        </div>
      </SketchCard>
    </aside>
  );
}
