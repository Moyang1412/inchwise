import AppKit

final class PostReviewOverviewView: NSView {
    private let store: WorkspaceStore
    private let platform = NSPopUpButton()
    private let period = NSPopUpButton()
    private let account = NSPopUpButton()
    private let posted = MetricCardView(title: "发布作品", value: "0")
    private let comparableWorks = MetricCardView(title: "有同龄播放数据", value: "0")
    private let incompleteWorks = MetricCardView(title: "缺播放数据", value: "0")
    private let rows: NSStackView
    var onOpenItem: ((String) -> Void)?
    var onOpenList: (() -> Void)?
    var onOpenAccounts: ((String?) -> Void)?
    var onRecord: ((NSView) -> Void)?

    init(store: WorkspaceStore) {
        self.store = store
        let (scroll, rows) = PanelUI.makeScrollStack(spacing: 8)
        self.rows = rows
        super.init(frame: .zero)
        let platforms = PlatformSpecRegistry.supportedPlatforms
        platform.addItems(withTitles: platforms)
        period.addItems(withTitles: ["近 7 天", "近 30 天", "近 90 天"])
        period.selectItem(at: 1)
        for filter in [platform, account, period] {
            filter.target = self
            filter.action = #selector(filterChanged)
        }
        let filters = NSStackView(views: [
            PanelUI.makeFormField(label: "平台", control: platform),
            PanelUI.makeFormField(label: "账号", control: account),
            PanelUI.makeFormField(label: "发布时间", control: period),
        ])
        filters.distribution = .fillEqually
        filters.spacing = 8
        let record = PanelUI.makeActionButton("平台数据…", target: self, action: #selector(recordTapped(_:)), prominent: true)
        let browse = PanelUI.makeActionButton("浏览全部条目…", target: self, action: #selector(openListTapped))
        let accounts = PanelUI.makeActionButton("分账号趋势…", target: self, action: #selector(openAccountsTapped))
        record.controlSize = .large
        let actions = NSStackView(views: [PanelUI.overviewTitle("复盘"), NSView(), record])
        actions.alignment = .centerY
        actions.spacing = ThemeTokens.Spacing.sm
        let secondaryActions = NSStackView(views: [NSView(), browse, accounts])
        secondaryActions.alignment = .centerY
        secondaryActions.spacing = ThemeTokens.Spacing.sm
        let stats = NSStackView(views: [posted, comparableWorks, incompleteWorks])
        stats.distribution = .fillEqually
        stats.alignment = .top
        stats.spacing = ThemeTokens.Spacing.lg
        let layout = NSStackView(views: [actions, secondaryActions, filters, stats, scroll])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = ThemeTokens.Spacing.lg
        layout.setCustomSpacing(0, after: actions)
        for row in [actions, secondaryActions, filters, stats, scroll] {
            row.widthAnchor.constraint(equalTo: layout.widthAnchor).isActive = true
        }
        PanelUI.pin(layout, inside: self, insets: PanelUI.overviewInsets, maximumWidth: PanelUI.overviewWidth)

    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        let platformName = platform.titleOfSelectedItem ?? "B站"
        let previous = account.selectedItem?.representedObject as? String
        let accounts = store.accounts.filter { $0.platform == platformName && $0.enabled }
        if account.numberOfItems == 0 || account.itemArray.dropFirst().compactMap({ $0.representedObject as? String }) != accounts.map(\.id)
            || account.itemArray.dropFirst().map(\.title) != accounts.map({ "\($0.brand) · \($0.displayName)" }) {
            account.removeAllItems()
            account.addItem(withTitle: "全部账号")
            for entry in accounts {
                let option = NSMenuItem(title: "\(entry.brand) · \(entry.displayName)", action: nil, keyEquivalent: "")
                option.representedObject = entry.id
                account.menu?.addItem(option)
            }
            account.select(account.itemArray.first { ($0.representedObject as? String) == previous } ?? account.item(at: 0))
        }
        let accountID = account.selectedItem?.representedObject as? String
        let days = [7, 30, 90][max(0, period.indexOfSelectedItem)]
        let entries = store.postReviewEntries(platform: platformName, accountID: accountID, days: days)
        let comparable = entries.filter { $0.views != nil }.count
        posted.update(value: PanelUI.formatMetricNumber(entries.count))
        comparableWorks.update(value: PanelUI.formatMetricNumber(comparable))
        incompleteWorks.update(value: PanelUI.formatMetricNumber(entries.count - comparable))
        let method = "只比较同平台、发布时间明确且发布记录唯一的作品。取发布后 18–30 小时内最接近 24 小时的一次累计播放；按账号筛选时需绑定账号。"
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let criteria = NSButton(checkboxWithTitle: "查看比较口径", target: self, action: #selector(toggleCriteria(_:)))
        criteria.state = showsCriteria ? .on : .off
        PanelUI.addFullWidthRow(criteria, to: rows)
        let explanation = PanelUI.makeCaption(method, size: 12)
        PanelUI.addFullWidthRow(explanation, to: rows)
        explanation.isHidden = !showsCriteria
        criteriaExplanation = explanation
        let visibleAccounts = accounts.filter { accountID == nil || $0.id == accountID }
        let accountLines = visibleAccounts.map { entry in
            let metrics = store.accountOverviewMetrics(for: entry)
            guard let followers = metrics.latestFollowers else { return "\(entry.displayName)：暂无账号快照" }
            return "\(entry.displayName)：\(PanelUI.formatMetricNumber(followers)) 粉丝 · 近 7 天 \(metrics.delta7dText) · 近 30 天 \(metrics.delta30dText) · \(metrics.lastUpdatedDate ?? "日期未知")"
        }
        if !accountLines.isEmpty {
            let accountSummary = PanelUI.makeCaption(accountLines.joined(separator: "\n"), size: 12)
            PanelUI.addFullWidthRow(accountSummary, to: rows)
        }
        PanelUI.addFullWidthRow(PanelUI.makeSectionTitle(comparable >= 2 ? "作品表现 · 按播放量排序" : "作品表现 · 样本不足，不作排名"), to: rows)
        if entries.isEmpty {
            let empty = PanelUI.makeEmptyState(symbol: "chart.bar.xaxis", brand: .insights, title: "暂无可复盘的作品", subtitle: "可切换筛选，或在作品的「数据选项」中补充发布时间与账号。")
            PanelUI.addFullWidthRow(empty, to: rows)
        }
        for entry in entries {
            let day = DateFormatter.localizedString(from: entry.publishedAt, dateStyle: .short, timeStyle: .none)
            let metric = entry.views.map { "\(PanelUI.formatMetricNumber($0)) 播放 · 发布后 \(String(format: "%.1f", entry.ageHours ?? 24)) 小时" } ?? "无同龄样本"
            let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
            card.onActivate = { [weak self] in self?.onOpenItem?(entry.item.id) }
            let title = PanelUI.makeInlineCaption(entry.item.title, size: 13, horizontalCompression: .defaultLow)
            title.font = ThemeTokens.Typography.listTitle
            title.textColor = .labelColor
            title.toolTip = entry.item.title
            let detail = PanelUI.makeInlineCaption("\(day) 发布 · \(metric)", horizontalCompression: .defaultLow)
            detail.font = ThemeTokens.Typography.mono
            let text = NSStackView(views: [title, detail])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = ThemeTokens.Spacing.xs
            let open = PanelUI.makeInlineButton("查看复盘", target: self, action: #selector(openItemTapped(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(entry.item.id)
            open.setAccessibilityLabel("查看复盘：\(entry.item.title)")
            let line = NSStackView(views: [text, NSView(), open])
            line.alignment = .centerY
            line.spacing = 8
            PanelUI.pin(line, inside: card, insets: NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4))
            card.revealOnHover([open])
            PanelUI.addFullWidthRow(card, to: rows)
        }
    }

    @objc private func filterChanged() { reload() }
    private var showsCriteria = false
    private weak var criteriaExplanation: NSTextField?
    @objc private func toggleCriteria(_ sender: NSButton) {
        showsCriteria = sender.state == .on
        criteriaExplanation?.isHidden = !showsCriteria
    }
    @objc private func recordTapped(_ sender: NSButton) { onRecord?(sender) }
    @objc private func openListTapped() { onOpenList?() }
    @objc private func openAccountsTapped() { onOpenAccounts?(account.selectedItem?.representedObject as? String) }
    @objc private func openItemTapped(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onOpenItem?(id) }
    }
}
