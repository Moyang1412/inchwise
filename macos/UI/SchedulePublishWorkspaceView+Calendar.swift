import AppKit

/// Calendar navigation for 排期: month/week mode, stepping, title, and day selection.
extension SchedulePublishWorkspaceView {
    @objc func prevMonthTapped() { stepCalendar(by: -1) }

    /// 月: move the month. 周: move the selection a week and keep the month in step with it.
    func stepCalendar(by step: Int) {
        let cal = Calendar.current
        if calendarView.displayMode == .week {
            selectedDate = cal.date(byAdding: .day, value: 7 * step, to: selectedDate) ?? selectedDate
            displayedMonth = selectedDate
        } else {
            displayedMonth = cal.date(byAdding: .month, value: step, to: displayedMonth) ?? displayedMonth
        }
        reload()
    }

    func updateCalendarTitle() {
        monthLabel.stringValue = calendarView.displayMode == .week
            ? CalendarMonthView.formatWeek(CalendarMonthView.weekDays(containing: selectedDate))
            : CalendarMonthView.formatMonth(displayedMonth)
    }

    @objc func calendarModeChanged() {
        let mode = CalendarDisplayMode(rawValue: modeControl.selectedSegment) ?? .month
        UserDefaults.standard.set(mode.rawValue, forKey: Self.calendarModeKey)
        calendarView.displayMode = mode
        if mode == .month { displayedMonth = selectedDate }
        updateCalendarTitle()
    }

    /// From 设置 › 通用: remember the choice and switch now.
    func applyCalendarMode(_ mode: CalendarDisplayMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: Self.calendarModeKey)
        setCalendarModeForTest(mode)
    }

    func setCalendarModeForTest(_ mode: CalendarDisplayMode) {
        modeControl.selectedSegment = mode.rawValue
        calendarView.displayMode = mode
        if mode == .month { displayedMonth = selectedDate }
        updateCalendarTitle()
    }

    @objc func todayTapped() {
        selectCalendarDay(Date())
    }

    func selectCalendarDay(_ date: Date) {
        displayedMonth = date
        selectedDate = date
        calendarView.displayedMonth = date
        calendarView.selectedDate = date
        updateCalendarTitle()
        refreshScheduleTitle()
    }

    @objc func nextMonthTapped() { stepCalendar(by: 1) }
}
