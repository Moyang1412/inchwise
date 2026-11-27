import type { KeyboardEvent } from 'react';
import { formatCompactNumber, PlatformLogo } from '../sketchbook';
import { addDaysToCivilDay } from '../../domain/followerTrends';
import type {
  CalendarDayEntry,
  CalendarPageData,
  MonthGridCell,
} from '../../domain/publishCalendar';

const WEEKDAYS = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'] as const;

export interface ScheduleCalendarGridProps {
  calendarData: CalendarPageData;
  selectedDay: string;
  onSelectDay: (day: string) => void;
  onQuickAddDay: (day: string) => void;
  onActivateEntry: (entry: CalendarDayEntry) => void;
}

export function ScheduleCalendarGrid({
  calendarData,
  selectedDay,
  onSelectDay,
  onQuickAddDay,
  onActivateEntry,
}: ScheduleCalendarGridProps) {
  const handleGridKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    let offset = 0;
    if (e.key === 'ArrowLeft') offset = -1;
    else if (e.key === 'ArrowRight') offset = 1;
    else if (e.key === 'ArrowUp') offset = -7;
    else if (e.key === 'ArrowDown') offset = 7;
    else if (e.key === 'Enter') {
      if (
        e.target instanceof HTMLElement &&
        e.target.closest('button, a, input, select, textarea')
      ) {
        return;
      }
      const entries = calendarData.dayMap.get(selectedDay) ?? [];
      if (entries.length > 0) {
        e.preventDefault();
        const firstPublished = entries.find((item) => item.kind === 'published');
        onActivateEntry(firstPublished ?? entries[0]);
      }
      return;
    } else {
      return;
    }

    e.preventDefault();
    onSelectDay(addDaysToCivilDay(selectedDay, offset));
  };

  const renderCell = (cell: MonthGridCell) => {
    const isSelected = cell.day === selectedDay;
    const shown = cell.entries.slice(0, 2);
    const overflow = Math.max(0, cell.entries.length - shown.length);

    return (
      <div
        key={cell.day}
        role="gridcell"
        aria-selected={isSelected}
        className="wb-calendar-cell"
        data-in-month={cell.inCurrentMonth ? 'true' : 'false'}
        data-future={cell.isFuture ? 'true' : 'false'}
        data-selected={isSelected ? 'true' : 'false'}
        data-testid={`calendar-cell-${cell.day}`}
        onClick={() => onSelectDay(cell.day)}
      >
        <div className="wb-cell-head">
          <span
            className="wb-cell-day-num tabular-nums"
            data-today={cell.isToday ? 'true' : 'false'}
          >
            {cell.dayNumber}
          </span>
          <div style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
            {cell.totalPlays > 0 ? (
              <span className="wb-cell-plays tabular-nums">
                ▶ {formatCompactNumber(cell.totalPlays)}
              </span>
            ) : null}
            <button
              type="button"
              className="wb-cell-quick-add"
              aria-label={`在 ${cell.day} 新建排期`}
              data-testid={`calendar-quick-add-${cell.day}`}
              onClick={(e) => {
                e.stopPropagation();
                onSelectDay(cell.day);
                onQuickAddDay(cell.day);
              }}
              onKeyDown={(e) => {
                if (e.key === 'Enter' || e.key === ' ') {
                  e.stopPropagation();
                }
              }}
            >
              +
            </button>
          </div>
        </div>

        {shown.map((entry) => (
          <div
            key={entry.id}
            className="wb-cell-chip"
            data-kind={entry.kind}
            title={entry.title}
          >
            <PlatformLogo platform={entry.platform} size={11} />
            <span className="wb-cell-chip-title">{entry.title}</span>
          </div>
        ))}

        {overflow > 0 ? (
          <span
            className="tabular-nums"
            style={{ fontSize: 10, color: 'var(--sketch-ink-muted)', paddingLeft: 2 }}
          >
            +{overflow} 条
          </span>
        ) : null}
      </div>
    );
  };

  return (
    <div>
      <div className="wb-calendar-weekdays" aria-hidden="true">
        {WEEKDAYS.map((wd) => (
          <div key={wd} className="wb-calendar-weekday">
            {wd}
          </div>
        ))}
      </div>
      <div
        role="grid"
        tabIndex={0}
        aria-label="发布排期月历"
        className="wb-calendar-grid"
        onKeyDown={handleGridKeyDown}
        data-testid="schedule-calendar-grid"
      >
        {calendarData.cells.map(renderCell)}
      </div>
    </div>
  );
}
