import AppKit

final class AccountTrendChartView: NSView {
    struct Point: Equatable {
        let date: String
        let followers: Int
    }

    var chartTitle: String = "粉丝趋势折线" { didSet { needsDisplay = true } }
    var points: [Point] = [] {
        didSet {
            hoveredIndex = nil
            if window != nil, !oldValue.isEmpty, oldValue != points { Motion.crossfade(self, duration: Motion.quick, key: "account.chart") }
            needsDisplay = true
        }
    }
    /// Platform colour of the account being shown.
    var tint: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    private(set) var hoveredIndex: Int? { didSet { if oldValue != hoveredIndex { needsDisplay = true } } }
    private var pointCoords: [NSPoint] = []
    private var chartTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let chartTrackingArea { removeTrackingArea(chartTrackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        chartTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard !pointCoords.isEmpty else { hoveredIndex = nil; return }
        if let nearest = pointCoords.enumerated().min(by: { abs($0.element.x - pt.x) < abs($1.element.x - pt.x) }),
           abs(nearest.element.x - pt.x) <= 44 {
            hoveredIndex = nearest.offset
        } else {
            hoveredIndex = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        pointCoords.removeAll()
        let card = bounds.insetBy(dx: 1, dy: 1)
        let bg = NSBezierPath(roundedRect: card, xRadius: ThemeTokens.Radius.lg, yRadius: ThemeTokens.Radius.lg)
        ThemeTokens.cardSurface.setFill()
        bg.fill()

        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: ThemeTokens.Typography.body,
            .foregroundColor: NSColor.labelColor,
        ]
        (chartTitle as NSString).draw(at: NSPoint(x: card.minX + 14, y: card.maxY - 24), withAttributes: titleAttr)

        if points.isEmpty {
            drawCenteredNotice("暂无生效快照；成功刷新后显示粉丝趋势。", in: card)
            return
        }
        if points.count == 1 {
            let only = points[0]
            drawCenteredNotice("当前仅有 1 个节点（\(only.date)：\(ChineseNumberParser.format(only.followers)) 粉），再录入 1 个日期即可连成趋势折线", in: card)
            return
        }

        let plot = NSRect(
            x: card.minX + 70,
            y: card.minY + 30,
            width: max(60, card.width - 96),
            height: max(40, card.height - 68)
        )

        let values = points.map(\.followers)
        let rawMin = values.min() ?? 0
        let rawMax = values.max() ?? 0
        let minVal: Double
        let maxVal: Double
        if rawMin == rawMax {
            let pad = max(10.0, Double(rawMin) * 0.1)
            minVal = max(0, Double(rawMin) - pad)
            maxVal = Double(rawMax) + pad
        } else {
            let span = Double(rawMax - rawMin)
            minVal = max(0, Double(rawMin) - span * 0.12)
            maxVal = Double(rawMax) + span * 0.12
        }
        let valSpan = max(1.0, maxVal - minVal)

        let labelAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        // Horizontal reference gridlines
        for step in 0...2 {
            let frac = CGFloat(step) / 2.0
            let y = plot.minY + plot.height * frac
            let grid = NSBezierPath()
            grid.move(to: NSPoint(x: plot.minX, y: y))
            grid.line(to: NSPoint(x: plot.maxX, y: y))
            ThemeTokens.hairlineBorder.setStroke()
            grid.lineWidth = 0.7
            grid.stroke()

            let tickVal = Int((minVal + valSpan * Double(frac)).rounded())
            let tickStr = ChineseNumberParser.format(tickVal) as NSString
            let tickSize = tickStr.size(withAttributes: labelAttr)
            tickStr.draw(at: NSPoint(x: plot.minX - tickSize.width - 8, y: y - tickSize.height / 2), withAttributes: labelAttr)
        }

        let coords: [NSPoint] = points.enumerated().map { idx, pt in
            let xFrac = CGFloat(idx) / CGFloat(max(1, points.count - 1))
            let yFrac = CGFloat((Double(pt.followers) - minVal) / valSpan)
            return NSPoint(x: plot.minX + plot.width * xFrac, y: plot.minY + plot.height * yFrac)
        }
        pointCoords = coords

        // Translucent fill under polyline
        let area = NSBezierPath()
        area.move(to: NSPoint(x: coords[0].x, y: plot.minY))
        for p in coords { area.line(to: p) }
        area.line(to: NSPoint(x: coords.last!.x, y: plot.minY))
        area.close()
        if let gradient = NSGradient(starting: tint.withAlphaComponent(0.02), ending: tint.withAlphaComponent(0.22)) { // unflipped: bottom → top
            gradient.draw(in: area, angle: 90)
        }

        // Main polyline
        let line = NSBezierPath()
        line.lineWidth = 2.2
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        line.move(to: coords[0])
        for p in coords.dropFirst() { line.line(to: p) }
        tint.setStroke()
        line.stroke()
        // Dense series read as a line; per-point markers only when there are few points (or under the pointer).
        let showsMarkers = points.count <= 14

        // Data points & X-axis dates
        let labelIndices: Set<Int> = points.count <= 4
            ? Set(0..<points.count)
            : [0, points.count / 2, points.count - 1]
        let datePara = NSMutableParagraphStyle()
        datePara.alignment = .center
        let dateAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: datePara,
        ]
        let valCalloutAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]

        for (idx, coord) in coords.enumerated() {
            let isHovered = (hoveredIndex == idx)
            if isHovered {
                let guide = NSBezierPath()
                guide.move(to: NSPoint(x: coord.x, y: plot.minY))
                guide.line(to: NSPoint(x: coord.x, y: plot.maxY))
                NSColor.tertiaryLabelColor.setStroke()
                guide.lineWidth = 1.0
                guide.stroke()
            }
            let isEnd = idx == coords.count - 1
            if showsMarkers || isHovered || isEnd {
                let r: CGFloat = isHovered ? 5.0 : 3.5
                let dotRect = NSRect(x: coord.x - r, y: coord.y - r, width: r * 2, height: r * 2)
                let dot = NSBezierPath(ovalIn: dotRect)
                (isEnd && !isHovered ? tint : ThemeTokens.elevatedSurface).setFill()
                dot.fill()
                tint.setStroke()
                dot.lineWidth = isHovered ? 2.5 : 2.0
                dot.stroke()
            }

            if labelIndices.contains(idx) {
                let dStr = String(points[idx].date.dropFirst(5)) as NSString
                dStr.draw(in: NSRect(x: coord.x - 24, y: plot.minY - 20, width: 48, height: 14), withAttributes: dateAttr)
            }
            if idx == 0 || idx == coords.count - 1 {
                let vStr = ChineseNumberParser.format(points[idx].followers) as NSString
                let vSize = vStr.size(withAttributes: valCalloutAttr)
                let vx = min(max(plot.minX, coord.x - vSize.width / 2), plot.maxX - vSize.width)
                let vy = min(plot.maxY - vSize.height + 8, coord.y + 7)
                vStr.draw(at: NSPoint(x: vx, y: vy), withAttributes: valCalloutAttr)
            }
        }

        if let hi = hoveredIndex, hi < coords.count, hi < points.count {
            let pt = points[hi]
            let prevDelta: String
            if hi > 0 {
                let diff = pt.followers - points[hi - 1].followers
                prevDelta = diff >= 0 ? " (+\(ChineseNumberParser.format(diff)))" : " (\(ChineseNumberParser.format(diff)))"
            } else {
                prevDelta = ""
            }
            let tipText = "\(pt.date) · \(ChineseNumberParser.format(pt.followers)) 粉\(prevDelta)"
            let tipAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ]
            let sz = (tipText as NSString).size(withAttributes: tipAttr)
            let boxW = sz.width + 14
            let boxH = sz.height + 8
            let tx = min(max(card.minX + 10, coords[hi].x - boxW / 2), card.maxX - boxW - 10)
            let ty = min(max(plot.minY + 8, coords[hi].y + 12), card.maxY - boxH - 8)
            let box = NSRect(x: tx, y: ty, width: boxW, height: boxH)
            let tipPath = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
            ThemeTokens.elevatedSurface.setFill()
            tipPath.fill()
            ThemeTokens.hairlineBorder.setStroke()
            tipPath.lineWidth = 0.8
            tipPath.stroke()
            (tipText as NSString).draw(at: NSPoint(x: box.minX + 7, y: box.minY + 4), withAttributes: tipAttr)
        }
    }

    private func drawCenteredNotice(_ text: String, in card: NSRect) {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attr: [NSAttributedString.Key: Any] = [
            .font: ThemeTokens.Typography.secondary,
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: para,
        ]
        (text as NSString).draw(in: NSRect(x: card.minX + 20, y: card.midY - 12, width: max(60, card.width - 40), height: 24), withAttributes: attr)
    }
}

extension AccountsWorkspaceView {
    func reloadBrandSummaryCards() {
        let summaries = store.brandSummaries()
        guard renderedBrandSummaries != summaries else { return }
        renderedBrandSummaries = summaries
        brandSummaryHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !summaries.isEmpty else { return }

        let card = PanelUI.makeCard(raised: true)
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = ThemeTokens.Spacing.sm
        let title = PanelUI.makeSectionTitle("品牌粉丝汇总")
        title.toolTip = "仅计入已启用账号的已生效快照"
        rows.addArrangedSubview(title)
        for summary in summaries { PanelUI.addFullWidthRow(makeBrandSummaryRow(summary), to: rows) }
        PanelUI.pin(rows, inside: card)
        PanelUI.addFullWidthRow(card, to: brandSummaryHost)
    }

    private func makeBrandSummaryRow(_ summary: BrandAccountSummary) -> NSView {
        let card = PanelUI.makeCard(filled: false)
        let brandLbl = PanelUI.makeInlineCaption(summary.brand, size: 12, horizontalCompression: .defaultLow)
        brandLbl.font = ThemeTokens.Typography.listTitle
        brandLbl.textColor = .labelColor
        brandLbl.toolTip = summary.brand
        let hasData = summary.accountsWithDataCount > 0
        let isPartial = summary.accountsWithDataCount < summary.enabledAccountCount
        let badgeText = !hasData ? "暂无快照" : isPartial ? "部分账号未采集" : summary.hasDateMismatch ? "日期不一致" : summary.enabledAccountCount > 1 ? "日期同步" : "已采集"
        let badgeTint: NSColor = !hasData ? .secondaryLabelColor : summary.hasDateMismatch || isPartial ? .systemOrange : .systemGreen
        let badge = StatusDotLabel(text: badgeText, tint: badgeTint)
        let hdr = NSStackView(views: [brandLbl, badge, NSView()])
        hdr.orientation = .horizontal
        hdr.alignment = .centerY
        hdr.spacing = 6

        let totalLbl = NSTextField(labelWithString: hasData ? "\(isPartial ? "已采集 " : "")\(ChineseNumberParser.format(summary.totalFollowers)) 粉" : "—")
        totalLbl.font = ThemeTokens.Typography.secondaryDigits
        totalLbl.alignment = .right
        totalLbl.textColor = .labelColor
        hdr.addArrangedSubview(totalLbl)

        let breakdownText = summary.platformBreakdowns.map { item in
            let f = item.followers.map { PanelUI.formatMetricNumber($0, compact: false) } ?? "暂无"
            return "\(PanelUI.displayPlatformName(item.platform)) \(f)"
        }.joined(separator: " · ")
        let breakdownLbl = PanelUI.makeCaption(breakdownText, size: 11)
        breakdownLbl.maximumNumberOfLines = 2

        let noticeLbl = NSTextField(labelWithString: summary.dateMismatchNotice)
        noticeLbl.font = summary.hasDateMismatch ? ThemeTokens.Typography.attention : ThemeTokens.Typography.caption
        noticeLbl.textColor = summary.hasDateMismatch ? .systemOrange : .secondaryLabelColor
        noticeLbl.lineBreakMode = .byWordWrapping
        noticeLbl.maximumNumberOfLines = 2
        noticeLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let col = NSStackView(views: [hdr, breakdownLbl, noticeLbl])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 5
        [hdr, breakdownLbl, noticeLbl].forEach { $0.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true }
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4))
        return card
    }

    func reloadChartAndSnapshotsTable() {
        let previous = renderedAccountHistory
        guard let selectedID = store.selectedAccountID,
              let acc = store.account(byID: selectedID) else {
            guard previous != nil else { return }
            renderedAccountHistory = nil
            showsAllSnapshots = false
            chartHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
            snapshotsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
            return
        }

        let activeAsc = store.accountSnapshotIndex.activeByAccount[selectedID] ?? []
        guard previous?.account != acc || previous?.snapshots != activeAsc else { return }
        renderedAccountHistory = (acc, activeAsc)
        if let previous, previous.account.id != acc.id { showsAllSnapshots = false }
        let limit = showsAllSnapshots ? Int.max : Self.recentSnapshotRows
        let shown = Array(activeAsc.reversed().prefix(limit))

        trendChartView.chartTitle = "\(acc.brand) · \(PanelUI.displayPlatformName(acc.platform)) 粉丝趋势"
        trendChartView.points = activeAsc.map { AccountTrendChartView.Point(date: $0.date, followers: $0.followers) }
        trendChartView.tint = PanelUI.platformColor(acc.platform)
        if chartHost.arrangedSubviews.isEmpty {
            trendChartView.translatesAutoresizingMaskIntoConstraints = false
            if !trendChartView.constraints.contains(where: { $0.firstAttribute == .height && $0.secondItem == nil && $0.isActive }) {
                trendChartView.heightAnchor.constraint(equalToConstant: 196).isActive = true
            }
            PanelUI.addFullWidthRow(trendChartView, to: chartHost)
        }

        let tableTitle = "历史快照（\(activeAsc.count) 条生效记录）"
        if let previous, previous.account.id == acc.id {
            if previous.snapshots == activeAsc { return }
            // The listed rows change in place while the 「显示全部」 line is there (or not) as before; it only recounts.
            let recent = Self.recentSnapshotRows
            if !previous.snapshots.isEmpty && !activeAsc.isEmpty, (previous.snapshots.count > recent) == (activeAsc.count > recent) {
                (snapshotsHost.arrangedSubviews.first as? NSTextField)?.stringValue = tableTitle
                applySnapshotRowChanges(shown.difference(from: Array(previous.snapshots.reversed().prefix(limit))))
                if let toggle = snapshotsHost.arrangedSubviews.last as? NSButton, toggle.identifier?.rawValue == "accounts.snapshots.show-all" {
                    toggle.title = snapshotToggleTitle(activeAsc.count)
                }
                return
            }
        }
        snapshotsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let tableHdr = PanelUI.makeSectionTitle(tableTitle)
        tableHdr.font = ThemeTokens.Typography.body
        snapshotsHost.addArrangedSubview(tableHdr)

        guard !activeAsc.isEmpty else {
            let canConnect = FollowerAPI.platforms.contains(acc.platform) && FollowerRefreshCoordinator.binding(for: acc, in: store) == nil
            let emptyCard = PanelUI.makeCard(filled: false)
            let emptyView = PanelUI.makeEmptyState(
                symbol: "chart.line.uptrend.xyaxis", brand: .insights,
                title: "暂无已生效快照",
                subtitle: "连接这个平台或直接在上方录入粉丝数后，历史快照会显示在这里。",
                actionTitle: canConnect ? "连接平台…" : "去录入数据",
                target: self,
                action: #selector(focusManualSnapshotFormTapped),
                actionProminent: false
            )
            PanelUI.pin(emptyView, inside: emptyCard, insets: NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14))
            PanelUI.addFullWidthRow(emptyCard, to: snapshotsHost)
            return
        }

        let colHeaderCard = PanelUI.makeCard(filled: false)
        let colSpecs: [(String, CGFloat?, NSTextAlignment)] = [
            ("日期", 76, .left),
            ("粉丝", 64, .right),
            ("播放/阅读", 68, .right),
            ("获赞", 52, .right),
            ("作品", 40, .right),
            ("来源", nil, .left),
            ("操作", 96, .right),
        ]
        let colHdrLabels = colSpecs.map { spec -> NSTextField in
            let lbl = NSTextField(labelWithString: spec.0)
            lbl.font = ThemeTokens.Typography.caption
            lbl.textColor = .secondaryLabelColor
            lbl.alignment = spec.2
            if let w = spec.1 {
                lbl.widthAnchor.constraint(equalToConstant: w).isActive = true
            } else {
                lbl.setContentHuggingPriority(.init(1), for: .horizontal)
                lbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)
            }
            return lbl
        }
        let colHdrRow = NSStackView(views: colHdrLabels)
        colHdrRow.orientation = .horizontal
        colHdrRow.alignment = .centerY
        colHdrRow.spacing = 6
        PanelUI.pin(colHdrRow, inside: colHeaderCard, insets: NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12))
        PanelUI.addFullWidthRow(colHeaderCard, to: snapshotsHost)

        for snap in shown {
            PanelUI.addFullWidthRow(makeSnapshotTableRow(snap), to: snapshotsHost)
        }
        if activeAsc.count > Self.recentSnapshotRows {
            let toggle = PanelUI.makeInlineButton(snapshotToggleTitle(activeAsc.count), target: self, action: #selector(toggleAllSnapshotsTapped))
            toggle.identifier = .init("accounts.snapshots.show-all")
            snapshotsHost.addArrangedSubview(toggle)
        }
    }

    static let recentSnapshotRows = 14
    private func snapshotToggleTitle(_ total: Int) -> String {
        showsAllSnapshots ? "只看最近 \(Self.recentSnapshotRows) 条" : "显示全部 \(total) 条"
    }

    @objc func toggleAllSnapshotsTapped() {
        showsAllSnapshots.toggle()
        renderedAccountHistory = nil
        if window != nil { Motion.crossfade(snapshotsHost, duration: Motion.reveal, key: "snapshots.toggle") }
        reloadChartAndSnapshotsTable()
    }

    private func applySnapshotRowChanges(_ changes: CollectionDifference<AccountSnapshotRecord>) {
        // The section and column headings remain mounted above the newest-first data rows.
        let headerCount = 2
        let existing = snapshotsHost.arrangedSubviews
        for case let .remove(offset, _, _) in changes.removals {
            existing[headerCount + offset].removeFromSuperview()
        }
        for case let .insert(offset, snapshot, _) in changes.insertions {
            let view = makeSnapshotTableRow(snapshot)
            view.translatesAutoresizingMaskIntoConstraints = false
            snapshotsHost.insertArrangedSubview(view, at: headerCount + offset)
            view.widthAnchor.constraint(equalTo: snapshotsHost.widthAnchor).isActive = true
        }
    }

    @objc func focusManualSnapshotFormTapped() {
        if let id = store.selectedAccountID, let acc = store.account(byID: id),
           FollowerAPI.platforms.contains(acc.platform), FollowerRefreshCoordinator.binding(for: acc, in: store) == nil {
            onConnectAccount?(acc)
            return
        }
        manualFormCard.scrollToVisible(manualFormCard.bounds.insetBy(dx: 0, dy: -20))
        window?.makeFirstResponder(followersField)
    }

    private func makeSnapshotTableRow(_ snap: AccountSnapshotRecord) -> NSView {
        let card = PanelUI.makeCard(filled: false)

        let dateLbl = NSTextField(labelWithString: snap.date)
        dateLbl.font = ThemeTokens.Typography.secondaryDigits
        dateLbl.widthAnchor.constraint(equalToConstant: 76).isActive = true

        let followersLbl = NSTextField(labelWithString: PanelUI.formatMetricNumber(snap.followers))
        followersLbl.font = ThemeTokens.Typography.secondaryDigits
        followersLbl.alignment = .right
        followersLbl.widthAnchor.constraint(equalToConstant: 64).isActive = true

        let viewsLbl = NSTextField(labelWithString: snap.views.map { PanelUI.formatMetricNumber($0) } ?? "—")
        viewsLbl.font = ThemeTokens.Typography.mono
        viewsLbl.textColor = .secondaryLabelColor
        viewsLbl.alignment = .right
        viewsLbl.widthAnchor.constraint(equalToConstant: 68).isActive = true

        let likesLbl = NSTextField(labelWithString: snap.likes.map { PanelUI.formatMetricNumber($0) } ?? "—")
        likesLbl.font = ThemeTokens.Typography.mono
        likesLbl.textColor = .secondaryLabelColor
        likesLbl.alignment = .right
        likesLbl.widthAnchor.constraint(equalToConstant: 52).isActive = true

        let worksLbl = NSTextField(labelWithString: snap.works.map { PanelUI.formatMetricNumber($0) } ?? "—")
        worksLbl.font = ThemeTokens.Typography.mono
        worksLbl.textColor = .secondaryLabelColor
        worksLbl.alignment = .right
        worksLbl.widthAnchor.constraint(equalToConstant: 40).isActive = true

        let sourceLbl = NSTextField(labelWithString: PanelUI.displayDataSource(snap.source))
        sourceLbl.font = ThemeTokens.Typography.caption
        sourceLbl.textColor = .secondaryLabelColor
        sourceLbl.lineBreakMode = .byTruncatingTail
        sourceLbl.setContentHuggingPriority(.init(1), for: .horizontal)
        sourceLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let editBtn = PanelUI.makeInlineButton("编辑", target: self, action: #selector(editSnapshotRowTapped(_:)))
        editBtn.identifier = NSUserInterfaceItemIdentifier(snap.id)
        let delBtn = PanelUI.makeInlineButton("删除", target: self, action: #selector(deleteSnapshotRowTapped(_:)))
        card.revealOnHover([editBtn, delBtn])
        delBtn.identifier = NSUserInterfaceItemIdentifier(snap.id)
        let actRow = NSStackView(views: [NSView(), editBtn, delBtn])
        actRow.orientation = .horizontal
        actRow.spacing = 8
        actRow.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
        actRow.setContentHuggingPriority(.required, for: .horizontal)

        let colsRow = NSStackView(views: [dateLbl, followersLbl, viewsLbl, likesLbl, worksLbl, sourceLbl, actRow])
        colsRow.orientation = .horizontal
        colsRow.alignment = .centerY
        colsRow.spacing = 6

        var stackViews: [NSView] = [colsRow]
        if !snap.previousValuesNote.isEmpty {
            let noteLbl = PanelUI.makeCaption("历史覆盖留痕：\(snap.previousValuesNote)", size: 11)
            noteLbl.maximumNumberOfLines = 2
            stackViews.append(noteLbl)
        }
        let col = NSStackView(views: stackViews)
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 4
        stackViews.forEach { $0.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true }
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
        return card
    }

    func beginEditingSnapshot(_ snap: AccountSnapshotRecord) {
        editingSnapshotID = snap.id
        store.selectedAccountID = snap.accountId
        dateField.stringValue = snap.date
        followersField.stringValue = "\(snap.followers)"
        viewsField.stringValue = snap.views.map { "\($0)" } ?? ""
        likesField.stringValue = snap.likes.map { "\($0)" } ?? ""
        worksField.stringValue = snap.works.map { "\($0)" } ?? ""
        if (snap.views != nil || snap.likes != nil || snap.works != nil), let row = moreFieldsRow.arrangedSubviews.first, row.isHidden {
            Motion.setRevealed(row, shown: true, in: manualFormCard)
            moreFieldsButton.title = "收起"
        }
        submitButton.title = "保存修改"
        cancelEditButton.isHidden = false
        editingNoteLabel.stringValue = "正在编辑 \(snap.date) 快照；提交后若同日已存在记录将覆盖并保留旧值备注"
        editingNoteLabel.isHidden = false
        formErrorLabel.isHidden = true
        manualFormCard.scrollToVisible(manualFormCard.bounds.insetBy(dx: 0, dy: -20))
        window?.makeFirstResponder(followersField)
    }

    func updateDateOverwriteHint() {
        guard editingSnapshotID == nil else { return }
        guard let accountID = store.selectedAccountID,
              case .success(let day) = ChineseNumberParser.normalizeDate(dateField.stringValue),
              let existing = store.existingActiveSnapshot(accountId: accountID, date: day) else {
            editingNoteLabel.isHidden = true
            return
        }
        editingNoteLabel.stringValue = "该日已有记录（\(PanelUI.formatMetricNumber(existing.followers)) 粉），提交将更新并保留旧值"
        editingNoteLabel.isHidden = false
    }

    @objc func editSnapshotRowTapped(_ sender: NSButton) {
        guard let snapID = sender.identifier?.rawValue,
              let snap = store.accountSnapshots.first(where: { $0.id == snapID }) else { return }
        beginEditingSnapshot(snap)
    }

    @objc func deleteSnapshotRowTapped(_ sender: NSButton) {
        guard let snapID = sender.identifier?.rawValue,
              let snap = store.accountSnapshots.first(where: { $0.id == snapID }) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定删除 \(snap.date) 的账号快照吗？"
        alert.informativeText = "粉丝数：\(PanelUI.formatMetricNumber(snap.followers)) · 来源：\(PanelUI.displayDataSource(snap.source))。删除后不可恢复。"
        alert.addButton(withTitle: "取消")
        let delete = alert.addButton(withTitle: "删除")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            if self.editingSnapshotID == snapID { self.clearFormTapped() }
            _ = self.store.deleteAccountSnapshot(id: snapID)
            self.reload()
            self.onMutated?()
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }
}

extension AccountsWorkspaceView: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        if (obj.object as? NSTextField) === dateField { updateDateOverwriteHint() }
    }
}
