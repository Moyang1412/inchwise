import AppKit

/// 今天 › 「刷新粉丝（N 次额度）」 and the 增量 / 总量 switch.
extension InboxFollowerDashboardView {
    func updateRefreshButton() {
        let count = FollowerRefreshCoordinator.shared.refreshCount(store: store, manual: true)
        refreshButton.isHidden = count == 0
        refreshButton.isEnabled = !refreshing
        refreshButton.title = refreshing ? "正在刷新…" : "刷新粉丝（\(count) 次额度）"
        refreshButton.toolTip = "现在去取每个已连接账号的粉丝数（每个账号 1 次 TikHub 额度）。" + (store.integrationCredentials.usesKeychain ? DailyRefreshScheduler.scheduleHint() : "")
    }

    @objc func refreshFollowersTapped() {
        guard !refreshing else { return }
        refreshing = true
        refreshGlyph.begin("tikhub")
        showRefreshProblems()
        updateRefreshButton()
        Task { @MainActor [weak self] in
            guard let self else { return }
            var partial: String?
            let outcome = await FollowerRefreshCoordinator.shared.refresh(store: self.store, manual: true) { report in
                // Some accounts came in and some didn't: say which, not just the success.
                if !report.succeeded.isEmpty, !report.failed.isEmpty || !report.skippedByDeadline.isEmpty || !report.skippedOffline.isEmpty {
                    partial = FollowerRefreshCoordinator.summary(for: report)
                }
            }
            self.refreshing = false
            switch outcome {
            case .updated: self.refreshGlyph.finish("tikhub", .done, problem: partial)
            case .nothingToRefresh, .alreadyRunning: self.refreshGlyph.finish("tikhub", .nothing)
            case .missingCredentials:
                self.refreshGlyph.finish("tikhub", .problem, problem: IntegrationError.missingKey(.tikHub).localizedDescription)
            case .failed(let message): self.refreshGlyph.finish("tikhub", .problem, problem: message)
            }
            self.showRefreshProblems()
            self.rendered = nil
            if !self.endingOn.isEmpty { self.reload(endingOn: self.endingOn) }
            self.updateRefreshButton()
        }
    }

    /// The note beside the buttons: every problem from the refreshes since the glyph last went quiet (a browser read
    /// finishing well doesn't wipe out a TikHub failure), hidden while there are none.
    func showRefreshProblems() {
        let text = refreshGlyph.problemText
        refreshNote.stringValue = text.map { $0.split(separator: "\n").joined(separator: "；") } ?? ""
        refreshNote.toolTip = text
        refreshNote.isHidden = text == nil
    }

    /// Shown when some enabled account's brand has a browser in the 浏览器助手: reading there costs no TikHub quota.
    func updateBrowserRefreshButton() {
        let profiles = SidecarBridgeService.shared.profileNames()
        let brands = Set(store.accounts.filter(\.enabled).map(\.brand))
        browserRefreshButton.isHidden = !brands.contains { SidecarBridgeService.profile(for: $0, in: profiles) != nil }
        browserRefreshButton.isEnabled = !browserRefreshing
        browserRefreshButton.title = browserRefreshing ? "正在用登录账号读…" : "用登录账号刷新"
        browserRefreshButton.identifier = .init("inchwise.today.follower-browser-refresh")
        browserRefreshButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        browserRefreshButton.toolTip = "用浏览器助手里登录的账号，直接从各平台后台读粉丝数和近 30 天曲线。不花 TikHub 额度，要一两分钟。"
    }

    /// Every brand's browser reads its platforms (one after another); the counts take effect at once, so the
    /// numbers and the curve here update when it's done. Only a problem leaves words beside the button.
    @objc func refreshThroughBrowserTapped() {
        guard !browserRefreshing else { return }
        browserRefreshing = true
        refreshGlyph.begin("browser")
        showRefreshProblems()
        updateBrowserRefreshButton()
        SidecarBridgeService.shared.collectTelemetry(brand: nil, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            self.browserRefreshing = false
            let summary = SidecarCollectReport.summary(from: res.output)
            let problem: String? = !res.ok
                ? "登录账号刷新失败：" + (res.errorText.isEmpty ? res.output : res.errorText)
                : summary.flatMap(Self.refreshProblem)
            // A report that can't be read says nothing either way: no check for it.
            self.refreshGlyph.finish("browser", problem != nil ? .problem : summary == nil ? .nothing : .done, problem: problem)
            self.showRefreshProblems()
            self.store.load()
            self.rendered = nil
            if !self.endingOn.isEmpty { self.reload(endingOn: self.endingOn) }
            self.updateBrowserRefreshButton()
        }
    }

    /// What to leave beside the button after a collect: nothing when every count took effect; else everything but
    /// the 「采集完成：…」 headline (a partial success still names the platforms that added nothing).
    static func refreshProblem(_ summary: String) -> String? {
        let lines = summary.split(separator: "\n").map(String.init)
        // 「采集完成：…已更新」 and 「…粉丝数和已有的一样，没有要改的」 are the good news, not a problem.
        let good = lines.first.map { $0.hasPrefix("采集完成：") || $0.hasPrefix("采集完成，粉丝数和已有的一样") } ?? false
        let rest = good ? Array(lines.dropFirst()) : lines
        return rest.isEmpty ? nil : rest.joined(separator: "\n")
    }

    /// The range's gain and how to say it: 「近 30 天 」 when both ends are complete, else 「自 9月3日 」 from the earliest
    /// record (tracking began midway, or today isn't refreshed yet) — a gain the chart already shows, never a bare 「—」.
    static func rangeDelta(_ trend: FollowerTrend, days: Int) -> (Int, String)? {
        if let period = trend.periodDelta { return (period, "近 \(days) 天 ") }
        return FollowerGrowthChart.rangeGain(trend.points).map { ($0.gain, $0.since.map { "自 \($0) " } ?? "近 \(days) 天 ") }
    }

    @objc func changeChartMode() {
        let mode: FollowerGrowthChart.Mode = chartModeControl.selectedSegment == 1 ? .total : .gain
        defaults.set(mode.rawValue, forKey: Self.chartModeKey)
        growthChart.mode = mode
    }

    /// 今天's big number: 「7.21 万」 from 10,000 up, plain digits below.
    static func totalText(_ value: Int) -> String {
        value >= 10_000 ? String(format: "%.2f 万", Double(value) / 10_000) : PanelUI.formatMetricNumber(value)
    }

    /// 「昨天」 / 「11月19日」 for a yyyy-MM-dd day.
    static func dayName(_ day: String) -> String {
        if day == FollowerAPI.day() { return "今天" }
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()), day == FollowerAPI.day(yesterday) { return "昨天" }
        let parts = day.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let date = Int(parts[2]) else { return day }
        return "\(month)月\(date)日"
    }
}
