import AppKit

/// Which platform the chart shows. Hovering a card previews it; picking it in 「全平台 ▾」, or clicking its card, keeps
/// it there after the pointer leaves, until 全平台 is picked again. Remembered between launches.
extension InboxFollowerDashboardView {
    static let chartPlatformKey = "CutLoom.followerTrends.chartPlatform"

    /// The platform kept on the chart, if it is still one of the cards.
    var pinnedChartPlatform: String? {
        get {
            guard let platform = defaults.string(forKey: Self.chartPlatformKey), !platform.isEmpty else { return nil }
            return chartPlatformPopup.itemArray.contains { $0.representedObject as? String == platform } ? platform : nil
        }
        set {
            defaults.set(newValue ?? "", forKey: Self.chartPlatformKey)
            selectPinnedItem()
            growthChart.highlightedPlatform = restingChartPlatform
        }
    }

    /// What the chart shows when no card is under the pointer: the open peek's platform, else the kept one.
    var restingChartPlatform: String? { peek.isShown ? peek.platform : pinnedChartPlatform }

    func makeChartPlatformPopup() -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.controlSize = .small
        popup.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        popup.target = self
        popup.action = #selector(chartPlatformPicked)
        popup.identifier = .init("cutloom.today.follower-chart-platform")
        popup.setAccessibilityLabel("曲线显示哪个平台")
        popup.toolTip = "曲线显示全平台还是某一个平台；点下面的平台卡片也会切过去"
        popup.setContentCompressionResistancePriority(.required, for: .horizontal)
        return popup
    }

    /// The menu lists 全平台 and the platforms that have a card now.
    func updateChartPlatformPopup(_ platforms: [String]) {
        let popup = chartPlatformPopup
        popup.removeAllItems()
        popup.addItem(withTitle: "全平台")
        for platform in platforms {
            popup.addItem(withTitle: PanelUI.displayPlatformName(platform))
            popup.lastItem?.representedObject = platform
        }
        popup.isHidden = platforms.count < 2
        selectPinnedItem()
        growthChart.highlightedPlatform = restingChartPlatform
    }

    private func selectPinnedItem() {
        let pinned = pinnedChartPlatform
        let index = chartPlatformPopup.itemArray.firstIndex { $0.representedObject as? String == pinned } ?? 0
        chartPlatformPopup.selectItem(at: index)
    }

    @objc private func chartPlatformPicked() {
        pinnedChartPlatform = chartPlatformPopup.selectedItem?.representedObject as? String
    }
}
