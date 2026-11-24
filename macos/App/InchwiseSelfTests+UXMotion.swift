import AppKit
import Foundation

extension AppDelegate {
    /// Verifies the unified motion language, UX state fixes, and real frame-budget performance on a large workspace.
    @MainActor
    static func verifyUXAndMotion(root: URL) -> String? {
        if let err = verifyMotionPrimitives() { return err }
        if let err = verifyUXImprovements(root: root.appendingPathComponent("ux")) { return err }
        if let err = verifyMotionPerformance(root: root.appendingPathComponent("perf")) { return err }
        return nil
    }

    @MainActor
    private static func verifyMotionPrimitives() -> String? {
        guard Motion.quick > 0, Motion.quick <= Motion.hoverOut, Motion.hoverOut < Motion.reveal,
              Motion.reveal < Motion.standard, Motion.standard < Motion.calm, Motion.calm < Motion.chartDraw,
              Motion.duration(Motion.none) == 0 else {
            return "ux-motion: timing scale must stay monotonically ordered"
        }

        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        guard let content = win.contentView else { return "ux-motion: missing window contentView" }

        // ReviewProgressBar: clamps [0, 1], layer-backed fill animates on change when Motion is not reduced.
        let bar = ReviewProgressBar(frame: NSRect(x: 20, y: 20, width: 240, height: 4))
        content.addSubview(bar)
        bar.layoutSubtreeIfNeeded()
        bar.fraction = 1.4
        guard abs(bar.fraction - 1.0) < 0.0001 else { return "ux-motion: progress bar must clamp upper bound" }
        bar.fraction = -0.3
        guard abs(bar.fraction) < 0.0001 else { return "ux-motion: progress bar must clamp lower bound" }
        bar.fraction = 0.45
        if !Motion.reduced {
            let fillHasAnim = bar.subviews.contains { $0.layer?.animation(forKey: "review.progress") != nil }
            guard fillHasAnim else { return "ux-motion: progress bar should animate width on fraction change" }
        }

        // ToastBannerView: rapid hide -> show must not be hidden by the earlier hide completion.
        let toast = ToastBannerView()
        toast.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            toast.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        content.layoutSubtreeIfNeeded()
        toast.show(message: "第一条", symbol: "checkmark.circle.fill", tint: .systemGreen)
        toast.hide()
        toast.show(message: "第二条", symbol: "checkmark.circle.fill", tint: .systemGreen)
        let deadline = Date().addingTimeInterval(0.35)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        guard !toast.isHidden, toast.alphaValue > 0.9 else {
            return "ux-motion: toast race guard failed (isHidden=\(toast.isHidden), alpha=\(toast.alphaValue))"
        }

        // Page entrance: attaches centred transform + opacity animations (not bottom-left drift).
        let page = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        content.addSubview(page)
        Motion.pageEnter(page)
        if !Motion.reduced {
            guard let settle = page.layer?.animation(forKey: "motion.settle") as? CASpringAnimation,
                  let fromTransform = (settle.fromValue as? NSValue)?.caTransform3DValue,
                  abs(fromTransform.m11 - 0.992) < 0.001,
                  abs(fromTransform.m41 - 160 * (1 - 0.992)) < 0.1,
                  page.layer?.animation(forKey: "motion.fade") != nil else {
                return "ux-motion: Motion.pageEnter should attach centred settle transform and fade animations"
            }
        }
        print("ux-motion-primitives: PASS (tokens, progress bar, toast race guard, pageEnter)")
        return nil
    }

    @MainActor
    private static func verifyUXImprovements(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        let dy: AccountRecord
        let bili: AccountRecord
        switch store.createAccount(brand: "测试号", platform: "抖音", displayName: "测试抖音", url: "", enabled: true, notes: "") {
        case .success(let acc): dy = acc
        case .failure(let err): return "ux-motion: create dy failed: \(err)"
        }
        switch store.createAccount(brand: "测试号", platform: "B站", displayName: "测试 B站", url: "", enabled: true, notes: "") {
        case .success(let acc): bili = acc
        case .failure(let err): return "ux-motion: create bili failed: \(err)"
        }

        let now = Date()
        do {
            try store.recordFollowerWorks(accountID: dy.id, platform: "抖音", works: [
                FollowerWork(id: "d1", title: "低赞抖音", url: nil, publishedAt: now.addingTimeInterval(-3_600), views: nil, likes: 120, comments: 5),
                FollowerWork(id: "d2", title: "高赞抖音", url: nil, publishedAt: now.addingTimeInterval(-7_200), views: nil, likes: 4_800, comments: 90),
            ], observedAt: now)
            try store.recordFollowerWorks(accountID: bili.id, platform: "B站", works: [
                FollowerWork(id: "b1", title: "低播作品", url: nil, publishedAt: now.addingTimeInterval(-3_600), views: 500, likes: 30, comments: 2),
                FollowerWork(id: "b2", title: "高播作品", url: nil, publishedAt: now.addingTimeInterval(-7_200), views: 9_800, likes: 210, comments: 15),
            ], observedAt: now)
        } catch {
            return "ux-motion: seed works failed: \(error.localizedDescription)"
        }

        // 1. AccountWorksSection: 抖音 sorts by likes ("赞最多"); B站 sorts by views ("播放最多").
        let defaults = UserDefaults(suiteName: "ux-motion.\(UUID().uuidString)")!
        defaults.set(1, forKey: "CutLoom.accountWorks.sort")
        let worksSection = AccountWorksSection(store: store, defaults: defaults)
        worksSection.show(account: dy)
        func findControl<T: NSView>(_ root: NSView, as type: T.Type) -> [T] {
            (root as? T).map { [$0] } ?? [] + root.subviews.flatMap { findControl($0, as: type) }
        }
        let seg = findControl(worksSection, as: NSSegmentedControl.self).first
        guard seg?.label(forSegment: 1) == "赞最多", worksSection.rows.first?.work.workID == "d2" else {
            return "ux-motion: 抖音 should label segment 1 '赞最多' and sort by likes (got \(seg?.label(forSegment: 1) ?? "nil"), first=\(worksSection.rows.first?.work.workID ?? "nil"))"
        }
        worksSection.show(account: bili)
        guard seg?.label(forSegment: 1) == "播放最多", worksSection.rows.first?.work.workID == "b2" else {
            return "ux-motion: B站 should label segment 1 '播放最多' and sort by views"
        }

        // 2. AccountsWorkspaceView: snapshot edit lifecycle + overwrite pre-hint + remainingPlatforms.
        let today = AccountsWorkspaceView.todayDateString()
        _ = store.recordAccountSnapshot(accountId: bili.id, date: today, followers: 1_234, views: 8_000, likes: nil, works: nil, source: "manual")
        let accountsView = AccountsWorkspaceView(store: store)
        store.selectedAccountID = bili.id
        accountsView.reload()
        guard !accountsView.editingNoteLabel.isHidden, accountsView.editingNoteLabel.stringValue.contains("1,234") else {
            return "ux-motion: date overwrite hint should appear when today already has a snapshot"
        }
        if let snap = store.accountSnapshots.first {
            accountsView.beginEditingSnapshot(snap)
            guard accountsView.submitButton.title == "保存修改", !accountsView.cancelEditButton.isHidden else {
                return "ux-motion: beginEditingSnapshot must switch button to 保存修改 and reveal 取消编辑"
            }
            // Switching account while editing must cancel editing so account A's snapshot can never overwrite account B.
            store.selectedAccountID = dy.id
            accountsView.reload()
            guard accountsView.editingSnapshotID == nil, accountsView.submitButton.title == "录入快照",
                  accountsView.cancelEditButton.isHidden, accountsView.followersField.stringValue.isEmpty,
                  (store.accountSnapshotIndex.activeByAccount[dy.id] ?? []).isEmpty else {
                return "ux-motion: switching accounts must cancel active snapshot editing"
            }
            // Defense in depth: direct submit with mismatched editingSnapshotID must be rejected cleanly.
            accountsView.editingSnapshotID = snap.id
            accountsView.followersField.stringValue = "9999"
            guard !accountsView.submitManualSnapshotForm(),
                  (store.accountSnapshotIndex.activeByAccount[dy.id] ?? []).isEmpty else {
                return "ux-motion: submitManualSnapshotForm must refuse cross-account snapshot edits"
            }
            store.selectedAccountID = bili.id
            accountsView.reload()
            accountsView.beginEditingSnapshot(snap)
            accountsView.clearFormTapped()
            guard accountsView.submitButton.title == "录入快照", accountsView.cancelEditButton.isHidden else {
                return "ux-motion: clearFormTapped must restore 录入快照 and hide 取消编辑"
            }
        }
        for platform in accountsView.remainingPlatforms(for: "测试号") {
            _ = store.createAccount(brand: "测试号", platform: platform, displayName: "测试 \(platform)", url: "", enabled: true, notes: "")
        }
        guard accountsView.remainingPlatforms(for: "测试号").isEmpty else {
            return "ux-motion: remainingPlatforms should be empty once all supported platforms are added"
        }

        // 3. PublishCalendarView: legend hides when no scheduled entries exist.
        let calendar = PublishCalendarView(store: store, defaults: defaults)
        calendar.reload()
        guard calendar.legendView?.isHidden == true else {
            return "ux-motion: calendar legend should hide when there are no scheduled entries"
        }

        // 4. WeeklyReportWindowController: next week disabled on current week + copy button feedback.
        let weekly = WeeklyReportWindowController(store: store, openWork: { _ in }, now: WeeklyReport.week(containing: Date()).start.addingTimeInterval(3 * 86_400))
        weekly.reload()
        guard weekly.nextButton?.isEnabled == false else {
            return "ux-motion: weekly report next-week button must be disabled on current week"
        }
        weekly.move(by: -1)
        guard weekly.nextButton?.isEnabled == true else {
            return "ux-motion: weekly report next-week button should enable after moving to previous week"
        }
        weekly.copyMarkdown()
        guard weekly.copyButton?.title == "已复制 ✓" else {
            return "ux-motion: weekly report copy button should confirm with 已复制 ✓"
        }

        // 5. CommandPaletteController + MainSplitViewController: includes accounts & works + empty state.
        let split = MainSplitViewController(store: store, persistLayout: false, layoutDefaults: defaults)
        _ = split.view
        let actions = split.buildPaletteActions()
        guard actions.contains(where: { $0.title.contains("高赞抖音") }),
              actions.contains(where: { $0.title.contains("账号：测试号") }),
              actions.contains(where: { $0.title == "周报" }) else {
            return "ux-motion: command palette must include works, accounts, and weekly report"
        }
        let palette = CommandPaletteController()
        palette.present(over: nil, actions: actions)
        palette.filterForTest("高赞抖音")
        guard palette.filteredCountForTest >= 1, !palette.isEmptyStateVisibleForTest else {
            return "ux-motion: command palette should match work titles"
        }
        palette.filterForTest("绝对不会匹配到的随机串 99999")
        guard palette.filteredCountForTest == 0, palette.isEmptyStateVisibleForTest else {
            return "ux-motion: command palette should show empty state when no results match"
        }
        palette.close()

        // 6. FollowerStatusItemController: clicking a platform row invokes onOpenPlatform.
        var openedPlatform: String?
        let status = FollowerStatusItemController(store: store, defaults: defaults, onOpenApp: {}, onOpenPlatform: { openedPlatform = $0 })
        let popoverContent = status.makeContentForSnapshot()
        func findPressables(_ view: NSView) -> [NSView] {
            var hits: [NSView] = (view.isAccessibilityElement() && view.accessibilityRole() == .button && view.accessibilityLabel()?.contains("B站") == true) ? [view] : []
            for sub in view.subviews { hits.append(contentsOf: findPressables(sub)) }
            return hits
        }
        guard let biliRow = findPressables(popoverContent.view).first, biliRow.accessibilityPerformPress(), openedPlatform == "B站" else {
            return "ux-motion: status popover platform row should open that platform (got \(openedPlatform ?? "nil"))"
        }

        print("ux-improvements: PASS (works sort, snapshot edit/hint, calendar legend, weekly report, palette search, menu-bar jump)")
        return nil
    }

    @MainActor
    private static func verifyMotionPerformance(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        let baseDate = Date()
        let platforms = ["B站", "抖音", "小红书", "YouTube"]
        var accountIDs: [String] = []
        for idx in 0..<20 {
            let platform = platforms[idx % platforms.count]
            if case .success(let acc) = store.createAccount(brand: "性能品牌 \(idx / 4)", platform: platform, displayName: "账号 \(idx)", url: "", enabled: true, notes: "") {
                accountIDs.append(acc.id)
                let works = (0..<40).map { j in
                    FollowerWork(id: "w-\(idx)-\(j)", title: "第 \(j + 1) 期测试作品标题用于验证长列表帧预算", url: nil,
                                 publishedAt: baseDate.addingTimeInterval(-Double((j + 1) * 43_200)),
                                 views: 1_000 + j * 137, likes: 80 + j * 11, comments: 5 + j)
                }
                _ = try? store.recordFollowerWorks(accountID: acc.id, platform: platform, works: works, observedAt: baseDate)
            }
        }
        for dayOffset in 0..<21 {
            let day = FollowerAPI.day(baseDate.addingTimeInterval(-Double(dayOffset) * 86_400))
            for (idx, id) in accountIDs.prefix(8).enumerated() {
                _ = store.recordAccountSnapshot(accountId: id, date: day, followers: 10_000 + (21 - dayOffset) * (30 + idx * 7),
                                                views: nil, likes: nil, works: nil, source: "manual")
            }
        }

        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760),
                           styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        let defaults = UserDefaults(suiteName: "ux-motion-perf.\(UUID().uuidString)")!

        // Measure 1: WorkReviewView rapid switching on an 800-work library.
        let review = WorkReviewView(store: store, defaults: defaults)
        review.frame = NSRect(x: 0, y: 0, width: 1200, height: 760)
        win.contentView = review
        review.reload()
        review.layoutSubtreeIfNeeded()
        let sampleIDs = Array(review.works.prefix(15).map(\.id))
        var switchTimesMs: [Double] = []
        for id in sampleIDs {
            let t0 = CFAbsoluteTimeGetCurrent()
            review.select(workID: id)
            review.layoutSubtreeIfNeeded()
            switchTimesMs.append((CFAbsoluteTimeGetCurrent() - t0) * 1_000)
        }
        let sortedSwitches = switchTimesMs.sorted()
        let medianSwitch = sortedSwitches[sortedSwitches.count / 2]

        // Measure 2: 200 rapid ReviewListRow selection/hover layer updates (pure GPU animation path).
        let tHover0 = CFAbsoluteTimeGetCurrent()
        let rows = Array(review.listRows.prefix(20))
        for round in 0..<10 {
            for (idx, row) in rows.enumerated() {
                row.isSelectedRow = (idx == round % rows.count)
            }
        }
        let hoverPerOpMs = ((CFAbsoluteTimeGetCurrent() - tHover0) * 1_000) / Double(max(rows.count * 10, 1))

        // Measure 3: FollowerGrowthChart mode + platform highlight switches (30 cycles).
        let chart = FollowerGrowthChart(defaults: defaults)
        chart.frame = NSRect(x: 0, y: 0, width: 880, height: FollowerGrowthChart.height)
        win.contentView = chart
        let trend = store.followerTrend(days: 30)
        let series = platforms.map { p -> FollowerGrowthChart.Series in
            let pt = store.followerTrend(platform: p, days: 30)
            return FollowerGrowthChart.Series(platform: p, points: pt.points, deltas: pt.dailyDeltas)
        }
        chart.update(series: series, dots: [], all: trend.points, allDeltas: trend.dailyDeltas)
        var chartTimesMs: [Double] = []
        for i in 0..<30 {
            let t0 = CFAbsoluteTimeGetCurrent()
            chart.mode = i % 2 == 0 ? .total : .gain
            chart.highlightedPlatform = i % 3 == 0 ? nil : platforms[i % platforms.count]
            chart.displayIfNeeded()
            chartTimesMs.append((CFAbsoluteTimeGetCurrent() - t0) * 1_000)
        }
        let sortedChart = chartTimesMs.sorted()
        let medianChart = sortedChart[sortedChart.count / 2]

        guard hoverPerOpMs < 2.0 else {
            return String(format: "ux-motion-perf: row state transition too slow (%.3f ms/op)", hoverPerOpMs)
        }
        guard medianChart < 16.0 else {
            return String(format: "ux-motion-perf: growth chart mode/highlight switch exceeded 16ms frame budget (median %.2f ms)", medianChart)
        }
        guard medianSwitch < 35.0 else {
            return String(format: "ux-motion-perf: review work switch median too slow on 800 works (%.2f ms)", medianSwitch)
        }
        print(String(format: "ux-motion-perf: PASS (800 works: review switch median %.2f ms, row transition %.3f ms/op, growth chart switch median %.2f ms)",
                     medianSwitch, hoverPerOpMs, medianChart))
        return nil
    }
}
