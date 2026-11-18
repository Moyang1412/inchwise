import AppKit

final class InboxAccountOverviewSection: NSView {
    var onSelectAccount: ((String) -> Void)?

    private let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
    private let contentStack = NSStackView()
    private let manageBtn = QuietButton(title: "管理账号 →", target: nil, action: nil)
    private(set) var renderedCardAccountIDs: [String] = []
    private(set) var renderedMetricsByAccountID: [String: AccountOverviewCardMetrics] = [:]
    private var cardAccountByRecognizer: [ObjectIdentifier: String] = [:]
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
        contentStack.spacing = 7
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        PanelUI.pin(contentStack, inside: card, insets: NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14))
    }

    func reload(store: WorkspaceStore, referenceDate: String? = nil) {
        let groups = store.brandGroupedOverviewMetrics(referenceDate: referenceDate)
        if let renderedGroups, renderedGroups.elementsEqual(groups, by: { $0.brand == $1.brand && $0.cards == $1.cards }) { return }
        renderedGroups = groups
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        renderedCardAccountIDs.removeAll()
        renderedMetricsByAccountID.removeAll()
        cardAccountByRecognizer.removeAll()

        let headerTitle = PanelUI.makeSectionTitle("分账号数据 · 按品牌分组")
        let headerSub = PanelUI.makeCaption("近 7 天 / 近 30 天增减；历史数据不足时不估算", size: 11)
        headerSub.toolTip = "点击账号卡片查看趋势详情"
        headerSub.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let titleCol = NSStackView(views: [headerTitle, headerSub])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 2

        manageBtn.target = self
        manageBtn.action = #selector(manageAllTapped)
        let hdrRow = NSStackView(views: [titleCol, NSView(), manageBtn])
        hdrRow.orientation = .horizontal
        hdrRow.alignment = .centerY
        hdrRow.spacing = 8
        PanelUI.addFullWidthRow(hdrRow, to: contentStack)

        guard !groups.isEmpty else {
            let empty = PanelUI.makeEmptyState(
                symbol: "person.2.slash",
                title: "暂无启用的分账号",
                subtitle: "前往「账号」页面新增或启用平台账号后，即可在此查看各账号粉丝变化。",
                actionTitle: "管理账号 →",
                target: self,
                action: #selector(manageAllTapped)
            )
            PanelUI.addFullWidthRow(empty, to: contentStack)
            return
        }

        for group in groups {
            let cards = group.cards.filter { $0.latestFollowers != nil }
            let missingCount = group.cards.count - cards.count
            if cards.isEmpty {
                let label = PanelUI.makeCaption("\(group.brand) · \(missingCount) 个账号还没有数据")
                let recordButton = PanelUI.makeActionButton("录入数据…", target: self, action: #selector(manageAllTapped))
                let emptyRow = NSStackView(views: [label, NSView(), recordButton])
                emptyRow.alignment = .centerY
                PanelUI.addFullWidthRow(emptyRow, to: contentStack)
                continue
            }
            let groupTitle = PanelUI.makeSectionTitle("\(group.brand)（\(group.cards.count) 个启用账号）", size: 12.5)
            contentStack.addArrangedSubview(groupTitle)

            for rowStart in stride(from: 0, to: cards.count, by: 4) {
                let rowEnd = min(rowStart + 4, cards.count)
                let slice = cards[rowStart..<rowEnd]
                var rowViews: [NSView] = slice.map { metrics in
                    renderedCardAccountIDs.append(metrics.account.id)
                    renderedMetricsByAccountID[metrics.account.id] = metrics
                    return makeAccountCard(metrics)
                }
                while rowViews.count < 4 {
                    rowViews.append(NSView())
                }
                let gridRow = NSStackView(views: rowViews)
                gridRow.orientation = .horizontal
                gridRow.distribution = .fillEqually
                gridRow.alignment = .top
                gridRow.spacing = 8
                PanelUI.addFullWidthRow(gridRow, to: contentStack)
            }
            if missingCount > 0 {
                contentStack.addArrangedSubview(PanelUI.makeCaption("另有 \(missingCount) 个账号还没有数据", size: 11))
            }
        }
    }

    private func makeAccountCard(_ metrics: AccountOverviewCardMetrics) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)

        let click = NSClickGestureRecognizer(target: self, action: #selector(accountCardClicked(_:)))
        card.addGestureRecognizer(click)
        cardAccountByRecognizer[ObjectIdentifier(click)] = metrics.account.id

        let platName = PanelUI.displayPlatformName(metrics.account.platform)
        let platformBadge = PillBadgeView(text: platName, tint: PanelUI.platformColor(metrics.account.platform))
        let nameLbl = NSTextField(labelWithString: metrics.account.displayName)
        nameLbl.font = .systemFont(ofSize: 12, weight: .semibold)
        nameLbl.textColor = .labelColor
        nameLbl.lineBreakMode = .byTruncatingTail

        var topViews: [NSView] = [platformBadge, nameLbl, NSView()]
        if metrics.pendingAgentCount > 0 {
            topViews.append(PillBadgeView(text: "待确认 \(metrics.pendingAgentCount)", tint: ThemeTokens.brandViolet))
        }
        let topRow = NSStackView(views: topViews)
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 5

        let followersText = metrics.latestFollowers.map { "\(ChineseNumberParser.format($0)) 粉" } ?? "暂无数据"
        let followersLbl = NSTextField(labelWithString: followersText)
        followersLbl.font = .monospacedDigitSystemFont(ofSize: 16, weight: .bold)
        followersLbl.textColor = metrics.latestFollowers == nil ? .secondaryLabelColor : .labelColor

        var midViews: [NSView] = [followersLbl, NSView()]
        if metrics.isStaleOver7Days {
            let staleLabel = metrics.daysSinceUpdate.map { "超 \($0) 天未更" } ?? "未录入"
            midViews.append(PillBadgeView(text: staleLabel, tint: .systemOrange))
        }
        let midRow = NSStackView(views: midViews)
        midRow.orientation = .horizontal
        midRow.alignment = .centerY
        midRow.spacing = 6

        let deltaLbl = NSTextField(labelWithString: "7天 \(metrics.delta7dText) · 30天 \(metrics.delta30dText)")
        deltaLbl.font = .systemFont(ofSize: 11, weight: .medium)
        deltaLbl.textColor = .secondaryLabelColor
        deltaLbl.lineBreakMode = .byTruncatingTail

        let footerText: String = {
            if let date = metrics.lastUpdatedDate {
                return "更新 \(date) · \(PanelUI.displayDataSource(metrics.lastSource))"
            }
            return "暂无粉丝快照"
        }()
        let footerLbl = NSTextField(labelWithString: footerText)
        footerLbl.font = .systemFont(ofSize: 10.5)
        footerLbl.textColor = .tertiaryLabelColor
        footerLbl.lineBreakMode = .byTruncatingTail

        let col = NSStackView(views: [topRow, midRow, deltaLbl, footerLbl])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 3
        [topRow, midRow, deltaLbl, footerLbl].forEach { $0.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true }
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
        return card
    }

    @objc private func accountCardClicked(_ recognizer: NSClickGestureRecognizer) {
        guard let id = cardAccountByRecognizer[ObjectIdentifier(recognizer)] else { return }
        onSelectAccount?(id)
    }

    @objc private func manageAllTapped() {
        onSelectAccount?("")
    }
}

extension InboxDashboardView {
    func makeCoverPosterCard(_ item: ContentItem) -> NSView {
        let wrap = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        wrap.isSelectedCard = (item.id == store.selectedID)

        let thumb = CoverThumbnailView()
        thumb.cornerRadius = ThemeTokens.Radius.sm
        thumb.configure(item: item, image: store.coverImage(for: item), compact: false)
        thumb.widthAnchor.constraint(equalToConstant: 160).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 90).isActive = true
        thumb.onClick = { [weak self] in
            let mode: WorkspaceMode = (item.status == "published") ? .insights : .studio
            self?.onSelectItem?(item.id, mode)
        }
        thumb.onDropFileURL = { [weak self] url in
            _ = self?.store.setCoverImage(itemID: item.id, from: url)
            self?.onMutated?()
        }

        let title = NSTextField(wrappingLabelWithString: item.title)
        title.font = .systemFont(ofSize: 11.5, weight: .semibold)
        title.textColor = .labelColor
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byTruncatingTail
        title.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let viewsCount = store.deduplicatedCumulativeRows(for: item.id, latestPerPlatform: true).compactMap { (($0["values"] as? [String: Any])?["views"] as? NSNumber)?.intValue }.reduce(0, +)
        let platLabel = item.platform.map { PanelUI.displayPlatformName($0) }
        let subStr = viewsCount > 0 ? "\(platLabel ?? "视频") · \(ChineseNumberParser.format(viewsCount)) 播放" : (platLabel ?? PanelUI.statusPresentation(item.status).label)
        let sub = NSTextField(labelWithString: subStr)
        sub.font = .systemFont(ofSize: 10.5)
        sub.textColor = .secondaryLabelColor
        sub.maximumNumberOfLines = 1
        sub.lineBreakMode = .byTruncatingTail

        let col = NSStackView(views: [thumb, title, sub])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 5
        col.translatesAutoresizingMaskIntoConstraints = false
        title.widthAnchor.constraint(equalToConstant: 160).isActive = true
        sub.widthAnchor.constraint(equalToConstant: 160).isActive = true
        PanelUI.pin(col, inside: wrap, insets: NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6))
        wrap.widthAnchor.constraint(equalToConstant: 172).isActive = true
        return wrap
    }
}
