import AppKit

/// 今天 › 「刷新粉丝（N 次额度）」 and the 增量 / 总量 switch.
extension InboxFollowerDashboardView {
    func updateRefreshButton() {
        let count = FollowerRefreshCoordinator.shared.refreshCount(store: store, manual: true)
        refreshButton.isHidden = count == 0
        refreshButton.isEnabled = !refreshing
        refreshButton.title = refreshing ? "正在刷新…" : "刷新粉丝（\(count) 次额度）"
        refreshButton.toolTip = "现在去取每个已连接账号的粉丝数（每个账号 1 次 TikHub 额度）。平时每天会自动取一次。"
    }

    @objc func refreshFollowersTapped() {
        guard !refreshing else { return }
        refreshing = true
        refreshNote.isHidden = true
        updateRefreshButton()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await FollowerRefreshCoordinator.shared.refresh(store: self.store, manual: true)
            self.refreshing = false
            switch outcome {
            case .updated, .nothingToRefresh, .alreadyRunning: self.refreshNote.isHidden = true
            case .missingCredentials:
                self.refreshNote.stringValue = IntegrationError.missingKey(.tikHub).localizedDescription
                self.refreshNote.isHidden = false
            case .failed(let message):
                self.refreshNote.stringValue = message
                self.refreshNote.isHidden = false
            }
            self.refreshNote.toolTip = self.refreshNote.stringValue
            self.rendered = nil
            if !self.endingOn.isEmpty { self.reload(endingOn: self.endingOn) }
            self.updateRefreshButton()
        }
    }

    @objc func changeChartMode() {
        let mode: FollowerGrowthChart.Mode = chartModeControl.selectedSegment == 1 ? .total : .gain
        defaults.set(mode.rawValue, forKey: Self.chartModeKey)
        growthChart.mode = mode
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
