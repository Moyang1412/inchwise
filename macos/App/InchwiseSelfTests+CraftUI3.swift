import AppKit
import Foundation

extension AppDelegate {
    /// Craft round 3 (Claude): own icon set, sidebar rhythm, account delete entry points,
    /// 数据解读 card, publish-day markers. Data rules live in +Round3 (Codex).
    @MainActor
    static func verifyCraftRound3UI(store: WorkspaceStore) -> String? {
        // Icon set: one cached 22 pt tile per workspace & appearance, named for VoiceOver.
        let aqua = NSAppearance(named: .aqua)
        let darkAqua = NSAppearance(named: .darkAqua)
        for mode in WorkspaceMode.allCases {
            let tile = BrandGlyphs.tile(for: mode)
            let lightTile = BrandGlyphs.tile(for: mode, appearance: aqua)
            let darkTile = BrandGlyphs.tile(for: mode, appearance: darkAqua)
            guard tile.size == NSSize(width: 22, height: 22), tile === BrandGlyphs.tile(for: mode),
                  lightTile === BrandGlyphs.tile(for: mode, appearance: aqua),
                  darkTile === BrandGlyphs.tile(for: mode, appearance: darkAqua),
                  lightTile !== darkTile,
                  tile.accessibilityDescription == mode.title, tile.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil
            else { return "craft-ui3: brand tile for \(mode.title)" }
        }
        let tileView = BrandTileImageView(mode: .inbox)
        tileView.appearance = aqua
        tileView.viewDidChangeEffectiveAppearance()
        let lightRef = tileView.image
        tileView.appearance = darkAqua
        tileView.viewDidChangeEffectiveAppearance()
        guard let lightRef, let darkRef = tileView.image, lightRef !== darkRef else {
            return "craft-ui3: BrandTileImageView must refresh tile on appearance switch"
        }

        // Sketch buttons & zero-size drawing safety: focus masks, disabled hover clearing, tiny/zero bounds.
        let quiet = QuietButton(frame: NSRect(x: 0, y: 0, width: 80, height: 28))
        quiet.title = "测试"
        quiet.isEnabled = false
        guard quiet.focusRingMaskBounds == quiet.bounds else { return "craft-ui3: QuietButton focus ring bounds" }
        let accent = AccentButton(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        accent.title = "主按钮"
        let tinyPill = PillButton(title: "刷新", symbol: "arrow.clockwise", target: nil, action: nil)
        tinyPill.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
        tinyPill.isEnabled = false
        for tinyView in [quiet, accent, tinyPill] as [NSView] {
            _ = tinyView.bitmapImageRepForCachingDisplay(in: tinyView.bounds).map { tinyView.cacheDisplay(in: tinyView.bounds, to: $0) }
        }
        let zeroHeightGlyph = NSView(frame: NSRect(x: 0, y: 0, width: 22, height: 0))
        BrandGlyphs.animate(.schedule, over: zeroHeightGlyph)
        guard (zeroHeightGlyph.layer?.sublayers?.filter { $0.name == "glyph.motion" }.isEmpty ?? true) else {
            return "craft-ui3: zero-height glyph view must not create motion overlay"
        }
        let narrowGrid = PublishCalendarGridView(store: store)
        narrowGrid.frame = NSRect(x: 0, y: 0, width: 10, height: 10)
        let weekDays = (0..<7).map { Date(timeIntervalSinceNow: Double($0) * 86_400) }
        narrowGrid.render(month: Date(), days: weekDays, entries: [], selectedDay: FollowerAPI.day(Date()))
        if let rep = narrowGrid.bitmapImageRepForCachingDisplay(in: narrowGrid.bounds) {
            narrowGrid.cacheDisplay(in: narrowGrid.bounds, to: rep)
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

        return nil
    }
}
