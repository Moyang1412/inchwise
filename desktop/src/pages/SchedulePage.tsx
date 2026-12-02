import { useCallback, useEffect, useMemo, useState, type CSSProperties } from 'react';
import {
  createPublishSchedule,
  deletePublishSchedule,
  updatePublishSchedule,
  type PublishScheduleDto,
} from '../api';
import { ScheduleCalendarGrid } from '../components/schedule/ScheduleCalendarGrid';
import { ScheduleDayPanel } from '../components/schedule/ScheduleDayPanel';
import { ScheduleModal } from '../components/schedule/ScheduleModal';
import {
  PlatformLogo,
  SketchButton,
  SplitPaneResizer,
  formatCompactNumber,
  normalizePlatformName,
  useResizablePaneWidth,
} from '../components/sketchbook';
import { fallbackBenchmarkTitle } from '../domain/benchmark';
import { addDaysToCivilDay, getLocalTodayDay } from '../domain/followerTrends';
import {
  buildCalendarData,
  computePublishingCadence,
  computeSelectedDaySummary,
  formatSelectedDayHeading,
  formatYearMonthTitle,
  getYearMonth,
  selectUnscheduledBenchmarks,
  shiftYearMonth,
  type CalendarDayEntry,
  type CalendarScheduledItem,
} from '../domain/publishCalendar';
import { useNavigation } from '../state/navigation';
import { useToast } from '../state/toast';
import { useSchedulePrefill, type ScheduleDraftPrefill } from '../state/workbenchDraft';
import { useWorkspace } from '../state/workspace';

const SCHEDULE_BRAND_KEY = 'inchwise.ui.scheduleBrand';
type ScheduleViewMode = 'month' | 'pipeline';

function readScheduleBrandPref(): string | null {
  try {
    const v = window.localStorage.getItem(SCHEDULE_BRAND_KEY);
    return v && v.trim() ? v.trim() : null;
  } catch {
    return null;
  }
}

function writeScheduleBrandPref(brand: string | null): void {
  try {
    if (brand) {
      window.localStorage.setItem(SCHEDULE_BRAND_KEY, brand);
    } else {
      window.localStorage.removeItem(SCHEDULE_BRAND_KEY);
    }
  } catch {
    // ignore
  }
}

export function SchedulePage() {
  const { snapshot, refreshSnapshot } = useWorkspace();
  const {
    navigateTo,
    pendingScheduleFocus,
    clearPendingScheduleFocus,
  } = useNavigation();
  const { schedulePrefill, clearSchedulePrefill } = useSchedulePrefill();
  const { showToast } = useToast();
  const rightPane = useResizablePaneWidth('scheduleDayPane', 308, 250, 440);

  const [todayDay, setTodayDay] = useState<string>(() => getLocalTodayDay());
  const currentMonth = getYearMonth(todayDay);

  useEffect(() => {
    const syncDate = () => {
      const nextDay = getLocalTodayDay();
      setTodayDay((prev) => (prev === nextDay ? prev : nextDay));
    };
    window.addEventListener('focus', syncDate);
    const timer = window.setInterval(syncDate, 60_000);
    return () => {
      window.removeEventListener('focus', syncDate);
      window.clearInterval(timer);
    };
  }, []);

  const [yearMonth, setYearMonth] = useState<string>(currentMonth);
  const [selectedDay, setSelectedDay] = useState<string>(todayDay);
  const [viewMode, setViewMode] = useState<ScheduleViewMode>('month');
  const [brandFilter, setBrandFilter] = useState<string | null>(() =>
    readScheduleBrandPref(),
  );

  const [modalOpen, setModalOpen] = useState(false);
  const [modalMode, setModalMode] = useState<'create' | 'edit'>('create');
  const [modalInitialDay, setModalInitialDay] = useState<string>(todayDay);
  const [editingSchedule, setEditingSchedule] = useState<PublishScheduleDto | null>(null);
  const [activePrefill, setActivePrefill] = useState<ScheduleDraftPrefill | null>(null);
  const [pipelineDropDay, setPipelineDropDay] = useState<string | null>(null);
  const [pipelineDragId, setPipelineDragId] = useState<string | null>(null);

  // Consume one-shot tray / cross-page schedule focus navigation
  useEffect(() => {
    if (!pendingScheduleFocus) return;
    if (
      pendingScheduleFocus.day &&
      /^\d{4}-\d{2}-\d{2}$/.test(pendingScheduleFocus.day)
    ) {
      setSelectedDay(pendingScheduleFocus.day);
      setYearMonth(getYearMonth(pendingScheduleFocus.day));
    }
    if (pendingScheduleFocus.brand !== undefined) {
      const clean = pendingScheduleFocus.brand?.trim() || null;
      setBrandFilter(clean);
      writeScheduleBrandPref(clean);
    }
    clearPendingScheduleFocus();
  }, [pendingScheduleFocus, clearPendingScheduleFocus]);

  // Consume cross-page "转为排期选题" prefill draft
  useEffect(() => {
    if (!schedulePrefill) return;
    setActivePrefill(schedulePrefill);
    setModalMode('create');
    setEditingSchedule(null);
    setModalInitialDay(schedulePrefill.scheduledDay || selectedDay || todayDay);
    setModalOpen(true);
    clearSchedulePrefill();
  }, [schedulePrefill, clearSchedulePrefill, selectedDay, todayDay]);

  const calendarData = useMemo(
    () => buildCalendarData(snapshot, yearMonth, brandFilter, todayDay),
    [snapshot, yearMonth, brandFilter, todayDay],
  );

  const effectiveBrand =
    brandFilter && calendarData.availableBrands.includes(brandFilter)
      ? brandFilter
      : null;

  const daySummary = useMemo(
    () =>
      computeSelectedDaySummary(
        snapshot,
        calendarData,
        selectedDay,
        effectiveBrand,
      ),
    [snapshot, calendarData, selectedDay, effectiveBrand],
  );

  const cadence = useMemo(
    () => computePublishingCadence(snapshot, effectiveBrand, todayDay),
    [snapshot, effectiveBrand, todayDay],
  );

  const unscheduledIdeas = useMemo(
    () => selectUnscheduledBenchmarks(snapshot, 8),
    [snapshot],
  );

  const pipelineDays = useMemo(() => {
    if (viewMode !== 'pipeline') return [];
    const start = addDaysToCivilDay(selectedDay, -3);
    // calendarData.dayMap already indexes all works and schedules across all months.
    return Array.from({ length: 14 }, (_, idx) => {
      const day = addDaysToCivilDay(start, idx);
      return {
        day,
        label: formatSelectedDayHeading(day, todayDay),
        entries: calendarData.dayMap.get(day) ?? [],
      };
    });
  }, [viewMode, selectedDay, calendarData, todayDay]);

  const handleSelectDay = useCallback(
    (day: string) => {
      setSelectedDay(day);
      const ym = getYearMonth(day);
      if (ym !== yearMonth) {
        setYearMonth(ym);
      }
    },
    [yearMonth],
  );

  const handleMoveScheduleDay = useCallback(
    async (scheduleId: string, nextDay: string) => {
      const existing = snapshot?.publishSchedules?.find((s) => s.id === scheduleId);
      if (!existing || existing.scheduledDay === nextDay) return;
      try {
        await updatePublishSchedule({
          id: scheduleId,
          scheduledDay: nextDay,
        });
        handleSelectDay(nextDay);
      } catch (err) {
        showToast({
          kind: 'error',
          message: `改期失败：${err instanceof Error ? err.message : String(err)}`,
        });
      }
    },
    [snapshot?.publishSchedules, handleSelectDay, showToast],
  );

  const handleDropBenchmarkIdea = useCallback(
    async (videoId: string, targetDay: string, silentCreate = false) => {
      const video = snapshot?.benchmarkVideos?.find((v) => v.id === videoId);
      if (!video) return;
      const title = fallbackBenchmarkTitle(video);
      const normPlat = normalizePlatformName(video.platform);
      const brand =
        effectiveBrand ??
        calendarData.availableBrands[0] ??
        snapshot?.accounts?.[0]?.brand ??
        '默认频道';
      const noteParts: string[] = [];
      if (video.notes.trim()) noteParts.push(`【拉片笔记】\n${video.notes.trim().slice(0, 600)}`);
      if (video.aiBreakdown.trim()) {
        noteParts.push(`【AI 结构拆解】\n${video.aiBreakdown.trim().slice(0, 600)}`);
      }
      if (video.sourceUrl.trim()) noteParts.push(`参考对标：${video.sourceUrl.trim()}`);
      const notes = noteParts.join('\n\n');

      handleSelectDay(targetDay);
      if (silentCreate) {
        try {
          await createPublishSchedule({
            title,
            brand,
            platforms: [normPlat],
            scheduledDay: targetDay,
            status: '待写稿',
            notes,
            benchmarkVideoId: video.id,
          });
          await refreshSnapshot();
          showToast({
            kind: 'success',
            message: `已将对标选题「${title}」排入 ${targetDay}`,
          });
        } catch (err) {
          showToast({
            kind: 'error',
            message: `排期失败：${err instanceof Error ? err.message : String(err)}`,
          });
        }
        return;
      }

      setActivePrefill({
        title,
        brand,
        platforms: [normPlat],
        notes,
        benchmarkVideoId: video.id,
        scheduledDay: targetDay,
      });
      setEditingSchedule(null);
      setModalMode('create');
      setModalInitialDay(targetDay);
      setModalOpen(true);
    },
    [
      snapshot?.benchmarkVideos,
      snapshot?.accounts,
      effectiveBrand,
      calendarData.availableBrands,
      handleSelectDay,
      refreshSnapshot,
      showToast,
    ],
  );

  const handleJumpToday = () => {
    setYearMonth(currentMonth);
    setSelectedDay(todayDay);
  };

  const openCreateModal = (day: string) => {
    setActivePrefill(null);
    setEditingSchedule(null);
    setModalMode('create');
    setModalInitialDay(day);
    setModalOpen(true);
  };

  const openEditModal = (entry: CalendarScheduledItem) => {
    setActivePrefill(null);
    setEditingSchedule(entry.schedule);
    setModalMode('edit');
    setModalInitialDay(entry.day);
    setModalOpen(true);
  };

  const handleActivateEntry = (entry: CalendarDayEntry) => {
    if (entry.kind === 'published') {
      navigateTo({
        tab: 'review',
        selectedAccountId: entry.accountId,
        selectedWorkId: entry.workId,
      });
    } else {
      openEditModal(entry);
    }
  };

  const handleDeleteSchedule = async (scheduleId: string) => {
    await deletePublishSchedule(scheduleId);
  };

  const showTodayBtn = yearMonth !== currentMonth || selectedDay !== todayDay;

  return (
    <section
      className="wb-studio-page wb-schedule-studio"
      style={{ '--wb-right-pane-width': `${rightPane.width}px` } as CSSProperties}
      aria-labelledby="schedule-page-title"
      data-testid="schedule-page"
    >
      <h1 id="schedule-page-title" className="visually-hidden">
        发布排期
      </h1>

      <div className="wb-schedule-cal-pane">
        <header className="wb-schedule-cal-header">
          <div className="wb-toolbar-row">
            <div className="wb-inline-actions" style={{ gap: 8 }}>
              <strong className="wb-schedule-month-title" data-testid="schedule-month-title">
                {formatYearMonthTitle(yearMonth, todayDay)}
              </strong>
              <div className="wb-cal-stepper" role="group" aria-label="月份切换">
                <button
                  type="button"
                  className="wb-cal-stepper-btn"
                  aria-label="上个月"
                  onClick={() => {
                    const prev = shiftYearMonth(yearMonth, -1);
                    setYearMonth(prev);
                    setSelectedDay(`${prev}-01`);
                  }}
                  data-testid="schedule-prev-month"
                >
                  ‹
                </button>
                {showTodayBtn ? (
                  <button
                    type="button"
                    className="wb-cal-stepper-btn wb-cal-stepper-btn--text"
                    onClick={handleJumpToday}
                    data-testid="schedule-today-btn"
                  >
                    今天
                  </button>
                ) : null}
                <button
                  type="button"
                  className="wb-cal-stepper-btn"
                  aria-label="下个月"
                  onClick={() => {
                    const next = shiftYearMonth(yearMonth, 1);
                    setYearMonth(next);
                    setSelectedDay(`${next}-01`);
                  }}
                  data-testid="schedule-next-month"
                >
                  ›
                </button>
              </div>

              <div className="sketch-segmented-group" role="group" aria-label="排期视图">
                <button
                  type="button"
                  className="sketch-segmented-btn"
                  aria-pressed={viewMode === 'month'}
                  onClick={() => setViewMode('month')}
                  data-testid="schedule-view-month"
                >
                  月历
                </button>
                <button
                  type="button"
                  className="sketch-segmented-btn"
                  aria-pressed={viewMode === 'pipeline'}
                  onClick={() => setViewMode('pipeline')}
                  data-testid="schedule-view-pipeline"
                >
                  双周清单
                </button>
              </div>
            </div>

            <div className="wb-inline-actions" style={{ gap: 8 }}>
              {calendarData.hasAnyScheduledInGrid ? (
                <div
                  className="wb-meta-line"
                  style={{ fontSize: 11 }}
                  data-testid="schedule-legend"
                >
                  <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
                    <span aria-hidden="true">●</span> 已发布
                  </span>
                  <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
                    <span aria-hidden="true">◌</span> 已排期
                  </span>
                </div>
              ) : null}

              {calendarData.availableBrands.length >= 2 ? (
                <select
                  className="sketch-select"
                  aria-label="按品牌筛选排期"
                  value={brandFilter ?? ''}
                  onChange={(e) => {
                    const next = e.target.value || null;
                    setBrandFilter(next);
                    writeScheduleBrandPref(next);
                  }}
                  data-testid="schedule-brand-filter"
                >
                  <option value="">全部账号</option>
                  {calendarData.availableBrands.map((b) => (
                    <option key={b} value={b}>
                      {b}
                    </option>
                  ))}
                </select>
              ) : null}

              <SketchButton
                variant="quiet"
                size="sm"
                onClick={() => openCreateModal(selectedDay)}
                data-testid="schedule-new-btn"
              >
                + 新建排期
              </SketchButton>
            </div>
          </div>

          <div className="wb-toolbar-row" style={{ gap: 8, flexWrap: 'wrap' }}>
            <p className="wb-schedule-summary" data-testid="schedule-month-summary">
              {calendarData.monthSummary.summaryText}
            </p>
            <div className="wb-inline-actions" style={{ gap: 6 }}>
              {cadence.streakWeeks >= 2 ? (
                <span
                  className="wb-cadence-pill wb-cadence-pill--streak tabular-nums"
                  data-testid="schedule-streak-pill"
                >
                  已连续更新 {cadence.streakWeeks} 周
                </span>
              ) : null}
              {cadence.hasFiveDayGap && unscheduledIdeas.length > 0 ? (
                <span
                  className="wb-cadence-pill wb-cadence-pill--gap"
                  data-testid="schedule-gap-notice"
                >
                  未来 5 天暂无排期 · 可从右侧选题储备拖入
                </span>
              ) : null}
              {brandFilter &&
              calendarData.monthSummary.publishedCount === 0 &&
              calendarData.monthSummary.scheduledCount === 0 ? (
                <SketchButton
                  variant="inline"
                  size="sm"
                  onClick={() => {
                    setBrandFilter(null);
                    writeScheduleBrandPref(null);
                  }}
                  data-testid="schedule-clear-brand-filter-btn"
                >
                  切回全部账号
                </SketchButton>
              ) : null}
            </div>
          </div>
        </header>

        {viewMode === 'month' ? (
          <ScheduleCalendarGrid
            calendarData={calendarData}
            selectedDay={selectedDay}
            onSelectDay={handleSelectDay}
            onQuickAddDay={openCreateModal}
            onActivateEntry={handleActivateEntry}
            onMoveScheduleDay={handleMoveScheduleDay}
            onDropBenchmarkIdea={handleDropBenchmarkIdea}
          />
        ) : (
          <div
            className="wb-pipeline-scroll sketch-scrollable"
            data-testid="schedule-pipeline-list"
          >
            {pipelineDays.map((row) => {
              const isSel = row.day === selectedDay;
              const isToday = row.day === todayDay;
              return (
                <div
                  key={row.day}
                  className="wb-pipeline-day-row"
                  data-selected={isSel ? 'true' : 'false'}
                  data-drop-target={pipelineDropDay === row.day ? 'true' : 'false'}
                  onClick={() => handleSelectDay(row.day)}
                  onDragOver={(e) => {
                    e.preventDefault();
                    if (pipelineDropDay !== row.day) setPipelineDropDay(row.day);
                  }}
                  onDragLeave={() => {
                    if (pipelineDropDay === row.day) setPipelineDropDay(null);
                  }}
                  onDrop={(e) => {
                    e.preventDefault();
                    setPipelineDropDay(null);
                    const id = e.dataTransfer?.getData('text/plain') || pipelineDragId;
                    setPipelineDragId(null);
                    if (!id) return;
                    if (id.startsWith('bench:')) {
                      const videoId = id.slice('bench:'.length).trim();
                      if (videoId) {
                        void handleDropBenchmarkIdea(videoId, row.day, Boolean(e.altKey));
                      }
                    } else {
                      void handleMoveScheduleDay(id, row.day);
                    }
                  }}
                >
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 1 }}>
                    <strong
                      className="tabular-nums"
                      style={{
                        fontSize: 12,
                        color: isToday ? 'var(--sketch-brand-blue)' : 'var(--sketch-ink)',
                      }}
                    >
                      {row.label}
                    </strong>
                    <span className="tabular-nums" style={{ fontSize: 10.5, color: 'var(--sketch-ink-muted)' }}>
                      {row.day}
                    </span>
                  </div>

                  <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, minWidth: 0 }}>
                    {row.entries.length === 0 ? (
                      <span style={{ fontSize: 11.5, color: 'var(--sketch-ink-muted)' }}>
                        暂无安排
                      </span>
                    ) : (
                      row.entries.map((entry) => (
                        <div
                          key={entry.id}
                          className="wb-cell-chip"
                          style={{ height: 23, padding: '0 7px', maxWidth: 260 }}
                          data-kind={entry.kind}
                          draggable={entry.kind === 'scheduled'}
                          onDragStart={(e) => {
                            if (entry.kind !== 'scheduled') return;
                            setPipelineDragId(entry.scheduleId);
                            try {
                              e.dataTransfer.setData('text/plain', entry.scheduleId);
                            } catch {
                              // ignore
                            }
                          }}
                          onDoubleClick={(e) => {
                            e.stopPropagation();
                            handleActivateEntry(entry);
                          }}
                        >
                          <PlatformLogo platform={entry.platform} size={12} />
                          <span className="wb-cell-chip-title">{entry.title}</span>
                          {entry.kind === 'published' && entry.views !== null ? (
                            <span
                              className="tabular-nums"
                              style={{ color: 'var(--sketch-ink-muted)', flexShrink: 0 }}
                            >
                              {formatCompactNumber(entry.views)}
                            </span>
                          ) : null}
                        </div>
                      ))
                    )}
                  </div>

                  <SketchButton
                    variant="inline"
                    size="sm"
                    onClick={(e) => {
                      e.stopPropagation();
                      handleSelectDay(row.day);
                      openCreateModal(row.day);
                    }}
                  >
                    + 排期
                  </SketchButton>
                </div>
              );
            })}
          </div>
        )}
      </div>

      <ScheduleDayPanel
        daySummary={daySummary}
        todayDay={todayDay}
        unscheduledIdeas={unscheduledIdeas}
        onScheduleBenchmarkIdea={(videoId, day) => {
          void handleDropBenchmarkIdea(videoId, day, false);
        }}
        resizer={
          <SplitPaneResizer
            width={rightPane.width}
            minWidth={rightPane.minWidth}
            maxWidth={rightPane.maxWidth}
            defaultWidth={rightPane.defaultWidth}
            side="left"
            invertDelta
            ariaLabel="拖动调整单日排期侧栏宽度"
            onChange={rightPane.updateWidth}
            onReset={rightPane.resetWidth}
          />
        }
        onSelectDay={handleSelectDay}
        onCreateOnDay={openCreateModal}
        onOpenPublishedInReview={(accountId, workId) =>
          navigateTo({
            tab: 'review',
            selectedAccountId: accountId,
            selectedWorkId: workId,
          })
        }
        onEditSchedule={openEditModal}
        onDeleteSchedule={handleDeleteSchedule}
      />

      <ScheduleModal
        open={modalOpen}
        mode={modalMode}
        initialDay={modalInitialDay}
        schedule={editingSchedule}
        reconciledWorks={
          editingSchedule
            ? snapshot?.reconciledSchedules?.reconciled?.[editingSchedule.id]
            : undefined
        }
        prefill={activePrefill}
        accounts={snapshot?.accounts ?? []}
        availableBrands={calendarData.availableBrands}
        onClose={() => {
          setModalOpen(false);
          setActivePrefill(null);
        }}
        onJumpToPublishedWork={(accountId, workId) =>
          navigateTo({
            tab: 'review',
            selectedAccountId: accountId,
            selectedWorkId: workId,
          })
        }
      />
    </section>
  );
}
