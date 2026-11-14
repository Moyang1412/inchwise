import AppKit

final class AccountTrendChartView: NSView {
    struct Point {
        let date: String
        let followers: Int
    }

    var chartTitle: String = "粉丝趋势折线" { didSet { needsDisplay = true } }
    var points: [Point] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let card = bounds.insetBy(dx: 1, dy: 1)
        let bg = NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12)
        ThemeTokens.cardSurface.setFill()
        bg.fill()
        ThemeTokens.hairlineBorder.setStroke()
        bg.lineWidth = 0.75
        bg.stroke()

        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]
        (chartTitle as NSString).draw(at: NSPoint(x: card.minX + 14, y: card.maxY - 24), withAttributes: titleAttr)

        if points.isEmpty {
            drawCenteredNotice("暂无生效快照数据，录入快照或采纳 Agent 投递后显示粉丝趋势折线", in: card)
            return
        }
        if points.count == 1 {
            let only = points[0]
            drawCenteredNotice("当前仅有 1 个节点（\(only.date)：\(ChineseNumberParser.format(only.followers)) 粉），再录入 1 个日期即可连成趋势折线", in: card)
            return
        }

        let plot = NSRect(
            x: card.minX + 64,
            y: card.minY + 28,
            width: max(60, card.width - 86),
            height: max(40, card.height - 64)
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

        // Translucent fill under polyline
        let area = NSBezierPath()
        area.move(to: NSPoint(x: coords[0].x, y: plot.minY))
        for p in coords { area.line(to: p) }
        area.line(to: NSPoint(x: coords.last!.x, y: plot.minY))
        area.close()
        ThemeTokens.brandBlue.withAlphaComponent(0.11).setFill()
        area.fill()

        // Main polyline
        let line = NSBezierPath()
        line.lineWidth = 2.2
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        line.move(to: coords[0])
        for p in coords.dropFirst() { line.line(to: p) }
        ThemeTokens.brandBlue.setStroke()
        line.stroke()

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
            let dotRect = NSRect(x: coord.x - 3.5, y: coord.y - 3.5, width: 7, height: 7)
            let dot = NSBezierPath(ovalIn: dotRect)
            ThemeTokens.elevatedSurface.setFill()
            dot.fill()
            ThemeTokens.brandBlue.setStroke()
            dot.lineWidth = 2
            dot.stroke()

            if labelIndices.contains(idx) {
                let dStr = String(points[idx].date.dropFirst(5)) as NSString
                dStr.draw(in: NSRect(x: coord.x - 28, y: plot.minY - 17, width: 56, height: 14), withAttributes: dateAttr)
            }
            if idx == 0 || idx == coords.count - 1 {
                let vStr = ChineseNumberParser.format(points[idx].followers) as NSString
                let vSize = vStr.size(withAttributes: valCalloutAttr)
                let vx = min(max(plot.minX, coord.x - vSize.width / 2), plot.maxX - vSize.width)
                let vy = min(plot.maxY - vSize.height + 8, coord.y + 6)
                vStr.draw(at: NSPoint(x: vx, y: vy), withAttributes: valCalloutAttr)
            }
        }
    }

    private func drawCenteredNotice(_ text: String, in card: NSRect) {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: para,
        ]
        (text as NSString).draw(in: NSRect(x: card.minX + 20, y: card.midY - 12, width: max(60, card.width - 40), height: 24), withAttributes: attr)
    }
}

extension AccountsWorkspaceView {
    func reloadBrandSummaryCards() {
        brandSummaryHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let summaries = store.brandSummaries()
        guard !summaries.isEmpty else { return }

        let title = PanelUI.makeSectionTitle("品牌跨平台粉丝汇总（仅计入已启用账号的已生效快照）", size: 13)
        brandSummaryHost.addArrangedSubview(title)

        let row = NSStackView()
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.alignment = .top
        row.spacing = 10

        for summary in summaries {
            row.addArrangedSubview(makeBrandSummaryCard(summary))
        }
        PanelUI.addFullWidthRow(row, to: brandSummaryHost)
    }

    private func makeBrandSummaryCard(_ summary: BrandAccountSummary) -> NSView {
        let card = PanelUI.makeCard(radius: 11)

        let brandLbl = PanelUI.makeSectionTitle(summary.brand, size: 13.5)
        let badge = PillBadgeView(
            text: summary.hasDateMismatch ? "日期不一致" : "日期同步",
            tint: summary.hasDateMismatch ? .systemOrange : .systemGreen
        )
        let hdr = NSStackView(views: [brandLbl, NSView(), badge])
        hdr.orientation = .horizontal
        hdr.alignment = .centerY
        hdr.spacing = 6

        let totalLbl = NSTextField(labelWithString: "\(ChineseNumberParser.format(summary.totalFollowers)) 粉")
        totalLbl.font = .monospacedDigitSystemFont(ofSize: 19, weight: .bold)
        totalLbl.textColor = .labelColor

        let breakdownText = summary.platformBreakdowns.map { item in
            let f = item.followers.map(ChineseNumberParser.format) ?? "暂无"
            return "\(item.platform) \(f)"
        }.joined(separator: " · ")
        let breakdownLbl = PanelUI.makeCaption(breakdownText, size: 11)
        breakdownLbl.maximumNumberOfLines = 2

        let noticeLbl = NSTextField(labelWithString: summary.dateMismatchNotice)
        noticeLbl.font = .systemFont(ofSize: 11, weight: summary.hasDateMismatch ? .medium : .regular)
        noticeLbl.textColor = summary.hasDateMismatch ? .systemOrange : .secondaryLabelColor
        noticeLbl.lineBreakMode = .byWordWrapping
        noticeLbl.maximumNumberOfLines = 2

        let col = NSStackView(views: [hdr, totalLbl, breakdownLbl, noticeLbl])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 5
        [hdr, breakdownLbl, noticeLbl].forEach { $0.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true }
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        return card
    }

    func reloadChartAndSnapshotsTable() {
        chartHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        snapshotsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }

        guard let selectedID = store.selectedAccountID,
              let acc = store.account(byID: selectedID) else {
            return
        }

        let activeAsc = store.accountSnapshots
            .filter { $0.accountId == selectedID && $0.status == AccountSnapshotStatus.active.rawValue }
            .sorted { $0.date < $1.date }

        trendChartView.chartTitle = "\(acc.brand) · \(acc.platform) 粉丝趋势（\(activeAsc.count) 个生效节点）"
        trendChartView.points = activeAsc.map { AccountTrendChartView.Point(date: $0.date, followers: $0.followers) }
        trendChartView.translatesAutoresizingMaskIntoConstraints = false
        trendChartView.heightAnchor.constraint(equalToConstant: 196).isActive = true
        PanelUI.addFullWidthRow(trendChartView, to: chartHost)

        let tableHdr = PanelUI.makeSectionTitle("快照台账明细（\(activeAsc.count) 条生效记录 · 支持编辑与删除）", size: 13.5)
        snapshotsHost.addArrangedSubview(tableHdr)

        guard !activeAsc.isEmpty else {
            let emptyCard = PanelUI.makeCard(radius: 10)
            let msg = PanelUI.makeCaption("暂无已生效快照，请在上方录入单日快照或导入官方 CSV。", size: 12)
            PanelUI.pin(msg, inside: emptyCard, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
            PanelUI.addFullWidthRow(emptyCard, to: snapshotsHost)
            return
        }

        let colHeaderCard = PanelUI.makeCard(radius: 8, borderAlpha: 0.05)
        let colSpecs: [(String, CGFloat?)] = [
            ("日期", 86), ("粉丝", 80), ("播放/阅读", 84), ("获赞", 72), ("作品", 50), ("来源", nil), ("操作", 112),
        ]
        let colHdrLabels = colSpecs.map { spec -> NSTextField in
            let lbl = NSTextField(labelWithString: spec.0)
            lbl.font = .systemFont(ofSize: 11, weight: .semibold)
            lbl.textColor = .secondaryLabelColor
            if let w = spec.1 {
                lbl.widthAnchor.constraint(equalToConstant: w).isActive = true
            } else {
                lbl.setContentHuggingPriority(.init(1), for: .horizontal)
            }
            return lbl
        }
        let colHdrRow = NSStackView(views: colHdrLabels)
        colHdrRow.orientation = .horizontal
        colHdrRow.alignment = .centerY
        colHdrRow.spacing = 8
        PanelUI.pin(colHdrRow, inside: colHeaderCard, insets: NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12))
        PanelUI.addFullWidthRow(colHeaderCard, to: snapshotsHost)

        for snap in activeAsc.reversed() {
            PanelUI.addFullWidthRow(makeSnapshotTableRow(snap), to: snapshotsHost)
        }
    }

    private func makeSnapshotTableRow(_ snap: AccountSnapshotRecord) -> NSView {
        let card = PanelUI.makeCard(radius: 9)

        let dateLbl = NSTextField(labelWithString: snap.date)
        dateLbl.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        dateLbl.widthAnchor.constraint(equalToConstant: 86).isActive = true

        let followersLbl = NSTextField(labelWithString: ChineseNumberParser.format(snap.followers))
        followersLbl.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        followersLbl.widthAnchor.constraint(equalToConstant: 80).isActive = true

        let viewsLbl = NSTextField(labelWithString: snap.views.map(ChineseNumberParser.format) ?? "—")
        viewsLbl.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        viewsLbl.textColor = .secondaryLabelColor
        viewsLbl.widthAnchor.constraint(equalToConstant: 84).isActive = true

        let likesLbl = NSTextField(labelWithString: snap.likes.map(ChineseNumberParser.format) ?? "—")
        likesLbl.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        likesLbl.textColor = .secondaryLabelColor
        likesLbl.widthAnchor.constraint(equalToConstant: 72).isActive = true

        let worksLbl = NSTextField(labelWithString: snap.works.map { "\($0)" } ?? "—")
        worksLbl.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        worksLbl.textColor = .secondaryLabelColor
        worksLbl.widthAnchor.constraint(equalToConstant: 50).isActive = true

        let sourceLbl = NSTextField(labelWithString: snap.source)
        sourceLbl.font = .systemFont(ofSize: 11)
        sourceLbl.textColor = .secondaryLabelColor
        sourceLbl.lineBreakMode = .byTruncatingTail
        sourceLbl.setContentHuggingPriority(.init(1), for: .horizontal)

        let editBtn = PanelUI.makeActionButton("编辑", target: self, action: #selector(editSnapshotRowTapped(_:)))
        editBtn.identifier = NSUserInterfaceItemIdentifier(snap.id)
        let delBtn = PanelUI.makeActionButton("删除", target: self, action: #selector(deleteSnapshotRowTapped(_:)))
        delBtn.identifier = NSUserInterfaceItemIdentifier(snap.id)
        let actRow = NSStackView(views: [editBtn, delBtn])
        actRow.orientation = .horizontal
        actRow.spacing = 6
        actRow.widthAnchor.constraint(greaterThanOrEqualToConstant: 112).isActive = true
        actRow.setContentHuggingPriority(.required, for: .horizontal)

        let colsRow = NSStackView(views: [dateLbl, followersLbl, viewsLbl, likesLbl, worksLbl, sourceLbl, actRow])
        colsRow.orientation = .horizontal
        colsRow.alignment = .centerY
        colsRow.spacing = 8

        var stackViews: [NSView] = [colsRow]
        if !snap.previousValuesNote.isEmpty {
            let noteLbl = PanelUI.makeCaption("历史覆盖留痕：\(snap.previousValuesNote)", size: 10.5)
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
        editingNoteLabel.stringValue = "正在编辑 \(snap.date) 快照；提交后若同日已存在记录将覆盖并保留旧值备注"
        editingNoteLabel.isHidden = false
        formErrorLabel.isHidden = true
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
        alert.informativeText = "粉丝数：\(ChineseNumberParser.format(snap.followers)) · 来源：\(snap.source)。删除后不可恢复。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            if editingSnapshotID == snapID {
                editingSnapshotID = nil
                editingNoteLabel.isHidden = true
            }
            _ = store.deleteAccountSnapshot(id: snapID)
            reload()
            onMutated?()
        }
    }
}
