import AppKit
import Foundation

extension AppDelegate {
    /// Claude's craft-round items: relative dates, calendar chip budget, menu-bar follower item.
    @MainActor
    static func verifyCraftRound(store: WorkspaceStore) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let formatter = ISO8601DateFormatter()
        guard let now = formatter.date(from: "2026-11-19T07:30:00Z") else { return "craft: bad fixture date" }
        func ago(_ days: Int, hour: Int = 14, minute: Int = 20) -> Date {
            let base = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))!
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)!
        }
        let expectations: [(Date, String)] = [
            (ago(0), "今天 14:20"),
            (ago(1), "昨天"),
            (ago(3), "3 天前"),
            (ago(6), "6 天前"),
        ]
        for (date, expected) in expectations {
            let actual = RelativeDateText.string(for: date, now: now, calendar: calendar)
            guard actual == expected else { return "craft: relative date expected \(expected), got \(actual)" }
        }
        let older = RelativeDateText.string(for: ago(9), now: now, calendar: calendar)
        guard older.hasSuffix("日"), !older.contains("天前") else { return "craft: dates older than a week should be absolute, got \(older)" }

        let fiveRow = CalendarMonthView.pillSlotLayout(forBoundsHeight: 322, rows: 5)
        let sixRow = CalendarMonthView.pillSlotLayout(forBoundsHeight: 322, rows: 6)
        guard fiveRow.maxVisible >= 2, sixRow.maxVisible >= 1, fiveRow.pillHeight >= 15 else {
            return "craft: calendar chip budget too small (5 rows \(fiveRow.maxVisible), 6 rows \(sixRow.maxVisible), h \(fiveRow.pillHeight))"
        }

        // Week view: Sunday-first week, 08–22 by default, stretched for early/late entries, chips render.
        let week = CalendarMonthView.weekDays(containing: now)
        guard week.count == 7, Calendar.current.component(.weekday, from: week[0]) == 1 else { return "craft: week view should be a Sunday-first week" }
        guard CalendarMonthView.weekHourRange(for: []) == (8, 22), CalendarMonthView.weekHourRange(for: [6, 23]) == (6, 24) else {
            return "craft: week view hour range wrong"
        }
        let weekView = CalendarMonthView(frame: NSRect(x: 0, y: 0, width: 680, height: 290))
        weekView.displayMode = .week
        weekView.selectedDate = now
        weekView.scheduleEntries = [
            CalendarScheduleEntry(itemID: "a", title: "周视图样例", platform: "B站", scheduledAt: formatter.string(from: ago(0, hour: 19, minute: 0))),
            CalendarScheduleEntry(itemID: "b", title: "同一小时", platform: "小红书", scheduledAt: formatter.string(from: ago(0, hour: 19, minute: 30))),
        ]
        guard let weekRep = weekView.bitmapImageRepForCachingDisplay(in: weekView.bounds) else { return "craft: week bitmap" }
        weekView.cacheDisplay(in: weekView.bounds, to: weekRep)
        guard weekView.lastRenderedPillCount == 2 else { return "craft: week view rendered \(weekView.lastRenderedPillCount) chips, expected 2" }
        guard CalendarMonthView.formatWeek(week).contains("–") else { return "craft: week title format" }

        let suite = "cutloom.selftest.statusitem.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return "craft: could not create defaults suite" }
        defer { defaults.removePersistentDomain(forName: suite) }
        guard FollowerStatusItemController.isEnabled(defaults) else { return "craft: menu-bar follower item should default to on" }
        let controller = FollowerStatusItemController(store: store, defaults: defaults) {}
        controller.install()
        guard controller.isInstalled else { return "craft: menu-bar follower item did not install" }
        controller.setEnabled(false)
        guard !controller.isInstalled, !FollowerStatusItemController.isEnabled(defaults) else {
            return "craft: menu-bar follower item did not turn off"
        }
        guard FollowerStatusItemController.compact(135_812) == "13.58 万", FollowerStatusItemController.compact(9_999) == (9_999).formatted() else {
            return "craft: follower total formatting changed"
        }

        // Editor: focus dimming keeps only the caret paragraph at full colour; duration target formatting.
        let (_, editor) = StudioScriptTextView.makeEditor()
        editor.string = "第一段开头。\n第二段正在写。\n第三段。"
        editor.dimsInactiveParagraphs = true
        editor.setSelectedRange(NSRange(location: 9, length: 0))
        guard editor.isDimmedForTest(at: 0), !editor.isDimmedForTest(at: 9), editor.isDimmedForTest(at: 16) else {
            return "craft: focus dimming should dim every paragraph except the caret's"
        }
        editor.dimsInactiveParagraphs = false
        guard !editor.isDimmedForTest(at: 0) else { return "craft: leaving focus mode should clear dimming" }
        guard StudioWorkspaceView.clock(42) == "0:42", StudioWorkspaceView.clock(125) == "2:05",
              StudioWorkspaceView.durationTargetKey("abc") == "CutLoom.durationTarget.abc",
              StudioWorkspaceView.durationTargetChoices == [30, 60, 90, 120, 180] else {
            return "craft: duration target formatting changed"
        }
        let ring = StudioWorkspaceView.progressRing(progress: 1.4, over: true)
        guard ring.size == NSSize(width: 12, height: 12) else { return "craft: duration ring should be 12 pt" }
        return verifyCraftUI(store: store)
    }
}
