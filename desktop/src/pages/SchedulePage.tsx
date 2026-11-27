import { useEffect, useMemo, useState } from 'react';
import { deletePublishSchedule, type PublishScheduleDto } from '../api';
import { ScheduleCalendarGrid } from '../components/schedule/ScheduleCalendarGrid';
import { ScheduleDayPanel } from '../components/schedule/ScheduleDayPanel';
import { ScheduleModal } from '../components/schedule/ScheduleModal';
import { SketchButton, SketchCard } from '../components/sketchbook';
import { getLocalTodayDay } from '../domain/followerTrends';
import {
  buildCalendarData,
  computeSelectedDaySummary,
  formatYearMonthTitle,
  getYearMonth,
  shiftYearMonth,
  type CalendarDayEntry,
  type CalendarScheduledItem,
} from '../domain/publishCalendar';
import { useNavigation } from '../state/navigation';
import { useSchedulePrefill, type ScheduleDraftPrefill } from '../state/workbenchDraft';
import { useWorkspace } from '../state/workspace';

const SCHEDULE_BRAND_KEY = 'inchwise.ui.scheduleBrand';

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
  const { snapshot } = useWorkspace();
  const { navigateTo } = useNavigation();
  const { schedulePrefill, clearSchedulePrefill } = useSchedulePrefill();

  const todayDay = getLocalTodayDay();
  const currentMonth = getYearMonth(todayDay);

  const [yearMonth, setYearMonth] = useState<string>(currentMonth);
  const [selectedDay, setSelectedDay] = useState<string>(todayDay);
  const [brandFilter, setBrandFilter] = useState<string | null>(() =>
    readScheduleBrandPref(),
  );

  const [modalOpen, setModalOpen] = useState(false);
  const [modalMode, setModalMode] = useState<'create' | 'edit'>('create');
  const [modalInitialDay, setModalInitialDay] = useState<string>(todayDay);
  const [editingSchedule, setEditingSchedule] = useState<PublishScheduleDto | null>(null);
  const [activePrefill, setActivePrefill] = useState<ScheduleDraftPrefill | null>(null);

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

  const daySummary = useMemo(
    () =>
      computeSelectedDaySummary(
        snapshot,
        calendarData,
        selectedDay,
        brandFilter && calendarData.availableBrands.includes(brandFilter)
          ? brandFilter
          : null,
      ),
    [snapshot, calendarData, selectedDay, brandFilter],
  );

  const handleSelectDay = (day: string) => {
    setSelectedDay(day);
    const ym = getYearMonth(day);
    if (ym !== yearMonth) {
      setYearMonth(ym);
    }
  };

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
    <section className="wb-page" aria-labelledby="schedule-page-title" data-testid="schedule-page">
      <header className="sketch-page-header">
        <div>
          <h1 id="schedule-page-title" className="sketch-page-title">
            发布排期
          </h1>
          <p className="sketch-page-subtitle" data-testid="schedule-month-summary">
            {calendarData.monthSummary.summaryText}
          </p>
        </div>

        <div className="wb-inline-actions">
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
            variant="primaryInk"
            size="sm"
            onClick={() => openCreateModal(selectedDay)}
            data-testid="schedule-new-btn"
          >
            + 新建排期
          </SketchButton>
        </div>
      </header>

      <div className="wb-schedule-layout">
        <SketchCard variant="raised">
          <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            <div className="wb-toolbar-row">
              <div className="wb-inline-actions">
                <SketchButton
                  variant="quiet"
                  size="sm"
                  aria-label="上个月"
                  onClick={() => {
                    const prev = shiftYearMonth(yearMonth, -1);
                    setYearMonth(prev);
                    setSelectedDay(`${prev}-01`);
                  }}
                  data-testid="schedule-prev-month"
                >
                  ‹
                </SketchButton>
                <strong
                  style={{ fontSize: 'var(--text-page-title)', minWidth: 84, textAlign: 'center' }}
                  data-testid="schedule-month-title"
                >
                  {formatYearMonthTitle(yearMonth, todayDay)}
                </strong>
                <SketchButton
                  variant="quiet"
                  size="sm"
                  aria-label="下个月"
                  onClick={() => {
                    const next = shiftYearMonth(yearMonth, 1);
                    setYearMonth(next);
                    setSelectedDay(`${next}-01`);
                  }}
                  data-testid="schedule-next-month"
                >
                  ›
                </SketchButton>
                {showTodayBtn ? (
                  <SketchButton
                    variant="inline"
                    size="sm"
                    onClick={handleJumpToday}
                    data-testid="schedule-today-btn"
                  >
                    回到今天
                  </SketchButton>
                ) : null}
              </div>

              {calendarData.hasAnyScheduledInGrid ? (
                <div className="wb-meta-line" data-testid="schedule-legend">
                  <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
                    <span className="wb-legend-swatch" /> 已发布
                  </span>
                  <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
                    <span className="wb-legend-swatch wb-legend-swatch--dashed" /> 已排期
                  </span>
                </div>
              ) : null}
            </div>

            <ScheduleCalendarGrid
              calendarData={calendarData}
              selectedDay={selectedDay}
              onSelectDay={handleSelectDay}
              onQuickAddDay={openCreateModal}
              onActivateEntry={handleActivateEntry}
            />
          </div>
        </SketchCard>

        <ScheduleDayPanel
          daySummary={daySummary}
          todayDay={todayDay}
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
      </div>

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
