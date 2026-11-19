import AppKit
import Foundation

extension AppDelegate {
    /// Craft round 3 (Claude): own icon set, sidebar rhythm, account delete entry points,
    /// 数据解读 card, publish-day markers, calendar release states. Data rules live in +Round3 (Codex).
    @MainActor
    static func verifyCraftRound3UI(store: WorkspaceStore) -> String? {
        // Icon set: one cached 22 pt tile per workspace, named for VoiceOver.
        for mode in WorkspaceMode.allCases {
            let tile = BrandGlyphs.tile(for: mode)
            guard tile.size == NSSize(width: 22, height: 22), tile === BrandGlyphs.tile(for: mode),
                  tile.accessibilityDescription == mode.title, tile.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil
            else { return "craft-ui3: brand tile for \(mode.title)" }
        }
        guard Set(WorkspaceMode.allCases.map { BrandGlyphs.gradient(for: $0).0 }).count == WorkspaceMode.allCases.count else {
            return "craft-ui3: every workspace tile needs its own colour"
        }
        guard SidebarPaneController.rowHeight >= 32, SidebarPaneController.rowSpacing >= 4, SidebarPaneController.sectionGap >= 16 else {
            return "craft-ui3: sidebar rows are crowded again"
        }

        // Account delete: discoverable from the card's right-click menu, routed through the undoable path.
        if let account = store.accounts.first {
            let accounts = AccountsWorkspaceView(store: store)
            let menu = accounts.makeAccountMenu(for: account)
            let titles = menu.items.map(\.title)
            guard titles.contains("删除这个平台…"), titles.contains("编辑…"), titles.contains("查看数据") else {
                return "craft-ui3: account context menu \(titles)"
            }
            guard let delete = menu.items.first(where: { $0.title == "删除这个平台…" }),
                  AccountsWorkspaceView.accountID(from: delete) == account.id else { return "craft-ui3: delete item must carry the account id" }
        }

        // 数据解读: hidden with nothing to say; numbers and names stand out.
        let insights = FollowerInsightsView()
        insights.update([])
        guard insights.isHidden else { return "craft-ui3: insights card must hide when empty" }
        let sample = FollowerInsight(kind: .gain, tag: "涨粉", text: "近 7 天涨粉最多的是小红书 +256，占全平台 +691 的 37%。",
                                     emphasis: ["小红书 +256", "37%"])
        insights.update([sample])
        guard !insights.isHidden, insights.renderedInsights == [sample] else { return "craft-ui3: insights card should show rows" }
        let styled = FollowerInsightsView.attributedText(sample)
        let emphasized = styled.attribute(.font, at: (sample.text as NSString).range(of: "37%").location, effectiveRange: nil) as? NSFont
        let plain = styled.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        guard emphasized != nil, emphasized != plain,
              styled.attribute(.foregroundColor, at: (sample.text as NSString).range(of: "37%").location, effectiveRange: nil) as? NSColor == .labelColor
        else { return "craft-ui3: insight numbers should be semibold label colour" }

        // Publish-day markers: matched to the chart's days; the tooltip names what went out.
        let points = (1...5).map { FollowerTrendPoint(date: "2026-11-0\($0)", followers: 100 + $0 * 10, missingAccountNames: []) }
        let chart = FollowerTrendView(points: points, dailyDeltas: [nil, 10, 10, 10, 10], usesOwnFocus: false)
        chart.markers = [PublishMarker(day: "2026-11-03", itemID: "a", title: "十个 Bot 组", platforms: ["小红书"]),
                         PublishMarker(day: "2026-12-01", itemID: "b", title: "范围外", platforms: ["小红书"])]
        guard chart.markerIndexes.keys.sorted() == [2] else { return "craft-ui3: markers should map onto chart days only" }
        guard chart.tooltipTextForTest(2).contains("发布「十个 Bot 组」"), !chart.tooltipTextForTest(1).contains("发布") else {
            return "craft-ui3: marker tooltip"
        }

        // Calendar release states: chips draw in the state the store reports; the legend lists all five.
        let calendar = CalendarMonthView(frame: NSRect(x: 0, y: 0, width: 720, height: 420))
        let now = Date()
        calendar.displayedMonth = now
        calendar.selectedDate = now
        var asked = 0
        calendar.releaseInfoProvider = { _, platform in
            asked += 1
            return ReleaseCalendarInfo(state: platform == "抖音" ? .failed : .awaitingUser, views: nil)
        }
        let iso = ISO8601DateFormatter().string(from: now)
        calendar.scheduleEntries = [CalendarScheduleEntry(itemID: "x", title: "待发一条", platform: "小红书", scheduledAt: iso),
                                    CalendarScheduleEntry(itemID: "x", title: "失败一条", platform: "抖音", scheduledAt: iso)]
        for mode in [CalendarDisplayMode.month, .week] {
            calendar.displayMode = mode
            if let rep = calendar.bitmapImageRepForCachingDisplay(in: calendar.bounds) {
                calendar.cacheDisplay(in: calendar.bounds, to: rep)
            }
            guard Set(calendar.renderedChipStates) == [.awaitingUser, .failed] else {
                return "craft-ui3: calendar \(mode) chips \(calendar.renderedChipStates)"
            }
        }
        guard asked == 2 else { return "craft-ui3: release state should be asked once per chip (asked \(asked))" }
        guard ReleaseStateLegend().titlesForTest == ["已发布", "已定时", "等你点发布", "计划中", "异常"] else { return "craft-ui3: legend" }
        return verifyCraftRound4UI() ?? verifyCraftRound5UI(store: store)
    }
}
