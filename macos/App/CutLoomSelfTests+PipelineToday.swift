import AppKit

extension AppDelegate {
    @MainActor
    static func verifyPipelineToday(root: URL) -> String? {
        func views(in view: NSView) -> [NSView] {
            guard !view.isHidden else { return [] }
            return [view] + view.subviews.flatMap { views(in: $0) }
        }

        let name = "CutLoom.PipelineTodayTest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { return "F3/F6 test defaults unavailable" }
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WorkspaceStore(rootOverride: root)
        let calendar = Calendar.autoupdatingCurrent
        let now = Date()
        let formatter = ISO8601DateFormatter()
        func time(daysOffset: Int) -> String {
            formatter.string(from: now.addingTimeInterval(Double(daysOffset) * 86_400))
        }

        let today = InboxDashboardView(store: store, defaults: defaults, tracksOnboardingCompletion: true)
        today.reload(now: now)
        let dayButtons = views(in: today).compactMap { $0 as? NSButton }.filter {
            $0.identifier?.rawValue == "cutloom.pipeline.week-day"
        }
        guard dayButtons.count == 7, today.visibleWeekDates.count == 7,
              today.visibleWeekDates.first.map({ calendar.component(.weekday, from: $0) }) == 2,
              today.visibleWeekDates.contains(calendar.startOfDay(for: now)),
              today.onboardingChecks == [false, false, false], today.visibleQueueItemIDs.isEmpty else {
            return "F3/F6 Today must render Monday–Sunday and an empty workspace checklist"
        }
        let schedule = SchedulePublishWorkspaceView(store: store)
        let day = today.visibleWeekDates[0]
        today.onSelectScheduleDay = { date in schedule.selectCalendarDay(date) }
        dayButtons.first(where: { $0.tag == 0 })?.performClick(nil)
        guard schedule.currentCalendarView.selectedDate == day, schedule.currentCalendarView.displayedMonth == day else {
            return "F3 week-cell click must open the selected calendar date"
        }

        var idea = ContentItem(raw: ["id": "idea", "title": "第一条想法", "createdAt": time(daysOffset: 0)])
        store.items = [idea]
        today.reload(now: now)
        guard today.onboardingChecks == [true, false, false] else { return "F6 first step was not checked" }
        idea.coreHook = "前五秒钩子"
        store.items = [idea]
        let resumed = InboxDashboardView(store: store, defaults: defaults, tracksOnboardingCompletion: true)
        resumed.reload(now: now)
        guard resumed.onboardingChecks == [true, true, false] else { return "F6 checklist must resume after reopening" }
        idea.scheduledAt = time(daysOffset: 0)
        store.items = [idea]
        resumed.reload(now: now)
        guard resumed.onboardingChecks.isEmpty, resumed.visibleQueueItemIDs == [idea.id] else {
            return "F6 checklist must disappear after this week's first schedule"
        }
        store.items = []
        let reopened = InboxDashboardView(store: store, defaults: defaults, tracksOnboardingCompletion: true)
        reopened.reload(now: now)
        guard reopened.onboardingChecks.isEmpty else { return "F6 completed checklist reappeared" }

        let recent = ContentItem(raw: ["id": "recent", "title": "刚改完", "createdAt": time(daysOffset: -1)])
        let stalled = ContentItem(raw: ["id": "stalled", "title": "卡住的选题", "createdAt": time(daysOffset: -9)])
        let due = (0..<3).map { index in
            ContentItem(raw: ["id": "due-\(index)", "title": "今日发布 \(index)", "scheduledAt": time(daysOffset: 0), "platform": "B站"])
        }
        let remaining = (0..<5).map { index in ContentItem(raw: ["id": "other-\(index)", "title": "其他 \(index)"]) }
        store.items = remaining + [recent, stalled] + due
        reopened.reload(now: now)
        let workbenchViews = views(in: reopened)
        let shownButtons = workbenchViews.compactMap { $0 as? NSButton }
        let shownLabels = workbenchViews.compactMap { ($0 as? NSTextField)?.stringValue }
        guard reopened.visibleQueueItemIDs == due.map(\.id) + [stalled.id, recent.id] + remaining.prefix(3).map(\.id),
              shownButtons.contains(where: { $0.title == "本周已排 3 条，目标 3 条" }),
              shownLabels.contains("+1"), shownLabels.contains("停在灵感 9 天") else {
            return "F3 queue priority, row limit, weekly overflow, or stall warning is wrong"
        }
        var openedList = false
        reopened.onBrowseAll = { openedList = true }
        shownButtons.first(where: { $0.title == "查看全部 →" })?.performClick(nil)
        guard openedList else { return "F3 查看全部 action did not request the list" }
        return nil
    }
}
