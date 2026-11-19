import AppKit

final class InboxAccountOverviewSection: NSView {
    var onSelectAccount: ((String) -> Void)?

    private let card = PanelUI.makeCard()
    private let contentStack = NSStackView()
    private lazy var manageBtn = PanelUI.makeInlineButton("管理账号", target: self, action: #selector(manageAllTapped))
    private(set) var renderedCardAccountIDs: [String] = []
    private(set) var renderedMetricsByAccountID: [String: AccountOverviewCardMetrics] = [:]
    private var renderedGroups: [(brand: String, cards: [AccountOverviewCardMetrics])]?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildLayout() {
        PanelUI.pinFill(card, inside: self)
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = ThemeTokens.Spacing.sm
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        PanelUI.pin(contentStack, inside: card)
    }

    func reload(store: WorkspaceStore, referenceDate: String? = nil) {
        let groups = store.brandGroupedOverviewMetrics(referenceDate: referenceDate)
        if let renderedGroups, renderedGroups.elementsEqual(groups, by: { $0.brand == $1.brand && $0.cards == $1.cards }) { return }
        renderedGroups = groups
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        renderedCardAccountIDs.removeAll()
        renderedMetricsByAccountID.removeAll()

        let hasMetrics = groups.contains { $0.cards.contains { $0.latestFollowers != nil } }
        let headerTitle = PanelUI.makeInlineCaption("账号数据", size: 13)
        headerTitle.font = ThemeTokens.Typography.listTitle
        headerTitle.textColor = .labelColor
        if !hasMetrics {
            // Only the section name is emphasised; the empty note stays quiet.
            let title = NSMutableAttributedString(string: "账号数据", attributes: [.font: ThemeTokens.Typography.listTitle, .foregroundColor: NSColor.labelColor])
            title.append(NSAttributedString(string: " · 暂无数据", attributes: [.font: ThemeTokens.Typography.body, .foregroundColor: NSColor.secondaryLabelColor]))
            headerTitle.attributedStringValue = title
        }
        headerTitle.toolTip = "按品牌查看近 7 天和近 30 天粉丝变化"
        let header = NSStackView(views: [headerTitle, NSView(), manageBtn])
        header.alignment = .centerY
        header.spacing = ThemeTokens.Spacing.sm
        PanelUI.addFullWidthRow(header, to: contentStack)
        guard hasMetrics else { return }

        for group in groups {
            let cards = group.cards.filter { $0.latestFollowers != nil }
            let missingCount = group.cards.count - cards.count
            if cards.isEmpty {
                let label = PanelUI.makeCaption("\(group.brand) · \(missingCount) 个账号还没有数据")
                let recordButton = PanelUI.makeInlineButton("录入数据…", target: self, action: #selector(manageAllTapped))
                let line = NSStackView(views: [label, NSView(), recordButton])
                line.alignment = .centerY
                let row = PanelUI.makeCard(filled: false)
                PanelUI.pinFill(line, inside: row)
                row.revealOnHover([recordButton])
                PanelUI.addFullWidthRow(row, to: contentStack)
                continue
            }
            let groupTitle = PanelUI.makeCaption("\(group.brand)（\(group.cards.count) 个启用账号）", size: 12)
            contentStack.addArrangedSubview(groupTitle)

            for metrics in cards {
                renderedCardAccountIDs.append(metrics.account.id)
                renderedMetricsByAccountID[metrics.account.id] = metrics
                PanelUI.addFullWidthRow(makeAccountRow(metrics), to: contentStack)
            }
            if missingCount > 0 {
                contentStack.addArrangedSubview(PanelUI.makeCaption("另有 \(missingCount) 个账号还没有数据", size: 11))
            }
        }
    }

    private func makeAccountRow(_ metrics: AccountOverviewCardMetrics) -> NSView {
        let account = metrics.account
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
        card.onActivate = { [weak self] in self?.onSelectAccount?(account.id) }

        let platform = StatusDotLabel(text: PanelUI.displayPlatformName(account.platform), tint: PanelUI.platformColor(account.platform), dotSize: 6)
        let name = PanelUI.makeInlineCaption(account.displayName, size: 12, horizontalCompression: .defaultLow)
        name.font = ThemeTokens.Typography.listTitle
        name.textColor = .labelColor
        name.toolTip = account.displayName
        let identity = NSStackView(views: [platform, name])
        identity.alignment = .centerY
        identity.spacing = ThemeTokens.Spacing.sm

        var details = ["7 天 \(metrics.delta7dText)", "30 天 \(metrics.delta30dText)"]
        if let date = metrics.lastUpdatedDate { details.append("更新 \(date) · \(PanelUI.displayDataSource(metrics.lastSource))") }
        if metrics.isStaleOver7Days, let days = metrics.daysSinceUpdate { details.append("超 \(days) 天未更新") }
        if metrics.pendingAgentCount > 0 { details.append("\(metrics.pendingAgentCount) 条待确认") }
        let detailText = details.joined(separator: " · ")
        let detailLabel = PanelUI.makeInlineCaption(detailText, horizontalCompression: .defaultLow)
        detailLabel.toolTip = detailText
        let text = NSStackView(views: [identity, detailLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = ThemeTokens.Spacing.xs

        let followers = PanelUI.makeInlineCaption(metrics.latestFollowers.map { "\(PanelUI.formatMetricNumber($0)) 粉" } ?? "暂无数据", size: 12)
        followers.font = ThemeTokens.Typography.secondaryDigits
        let open = PanelUI.makeInlineButton("查看数据", target: self, action: #selector(openAccountTapped(_:)))
        open.identifier = NSUserInterfaceItemIdentifier(account.id)
        open.setAccessibilityLabel("查看数据：\(account.displayName)")
        let row = NSStackView(views: [text, NSView(), followers, open])
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.sm
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4))
        card.revealOnHover([open])
        return card
    }

    @objc private func openAccountTapped(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onSelectAccount?(id) }
    }

    @objc private func manageAllTapped() {
        onSelectAccount?("")
    }
}
