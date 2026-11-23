import AppKit

/// What the follower section shows. 「全部账号 ▾」 narrows the total, the chart and the cards to one brand's accounts.
/// 「全平台 ▾」 picks the chart's platform: hovering a card previews it; picking it there, or clicking its card, keeps it
/// after the pointer leaves, until 全平台 is picked again. Both are remembered between launches.
extension InboxFollowerDashboardView {
    static let chartModeKey = "CutLoom.followerTrends.chartMode"
    static let chartPlatformKey = "CutLoom.followerTrends.chartPlatform"
    static let chartBrandKey = "CutLoom.followerTrends.brand"

    /// Everything besides the trend that this section draws from: the counts themselves (a capture time, the 90-day
    /// streak behind the milestone), works, accounts, photos, how many accounts a refresh would query. A save
    /// elsewhere (a 复盘 note) changes the workspace's revision but none of these, so it no longer rebuilds the section.
    var pageInputs: FollowerPageInputs {
        FollowerPageInputs(snapshots: store.accountSnapshots, works: store.allPublishedWorks(), accounts: store.accounts,
                           images: store.remoteImageRevision, brand: chartBrand, profiles: SidecarBridgeService.shared.profileNames(),
                           refreshCount: FollowerRefreshCoordinator.shared.refreshCount(store: store, manual: true))
    }

    /// The brands with an enabled account, in the order 账号 lists them.
    var followerBrands: [String] {
        var seen = Set<String>()
        return store.accounts.filter(\.enabled).map(\.brand).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The brand picked in 「全部账号 ▾」, if it still has an enabled account; nil is every account.
    var chartBrand: String? {
        guard let brand = defaults.string(forKey: Self.chartBrandKey), !brand.isEmpty, followerBrands.count > 1,
              followerBrands.contains(brand) else { return nil }
        return brand
    }

    func makeChartBrandPopup() -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.controlSize = .small
        popup.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        popup.target = self
        popup.action = #selector(chartBrandPicked)
        popup.identifier = .init("inchwise.today.follower-brand")
        popup.setAccessibilityLabel("粉丝数据看哪个账号")
        popup.toolTip = "总数、曲线和平台卡片只算这个账号的，或者全部账号加起来"
        popup.setContentCompressionResistancePriority(.required, for: .horizontal)
        return popup
    }

    func updateChartBrandPopup() {
        let popup = chartBrandPopup
        let brands = followerBrands
        popup.removeAllItems()
        popup.addItem(withTitle: "全部账号")
        for brand in brands {
            popup.addItem(withTitle: brand)
            popup.lastItem?.representedObject = brand
        }
        popup.isHidden = brands.count < 2
        peek.brand = chartBrand
        let index = popup.itemArray.firstIndex { $0.representedObject as? String == chartBrand } ?? 0
        popup.selectItem(at: index)
    }

    /// What the empty state still offers: the account menu (the picked brand may just have no data yet, so it can be
    /// switched back) and 用登录账号刷新, the way to get the first counts without TikHub.
    func emptyStateControls() -> [NSView] {
        updateChartBrandPopup()
        updateBrowserRefreshButton()
        return [refreshNote, refreshGlyph, browserRefreshButton, chartBrandPopup]
    }

    @objc private func chartBrandPicked() {
        defaults.set(chartBrandPopup.selectedItem?.representedObject as? String ?? "", forKey: Self.chartBrandKey)
        // The open peek lists the old choice's accounts.
        peek.close()
        peek.brand = chartBrand
        rendered = nil
        reload(endingOn: endingOn)
    }

    /// The platform kept on the chart, if it is still one of the cards. With one card left there is no menu to switch
    /// back with, so the chart rests on 全平台 (the choice stays saved for when the other cards return).
    var pinnedChartPlatform: String? {
        get {
            guard !chartPlatformPopup.isHidden, let platform = defaults.string(forKey: Self.chartPlatformKey),
                  !platform.isEmpty else { return nil }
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
        popup.identifier = .init("inchwise.today.follower-chart-platform")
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
        updateChartBrandPopup()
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

struct FollowerPageInputs: Equatable {
    let snapshots: [AccountSnapshotRecord]
    let works: [PublishedWork]
    let accounts: [AccountRecord]
    let images: Int
    let brand: String?
    let profiles: [String]
    let refreshCount: Int
}
