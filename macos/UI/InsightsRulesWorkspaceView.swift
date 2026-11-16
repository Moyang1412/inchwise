import AppKit

final class InsightsRulesWorkspaceView: NSView, NSTextFieldDelegate {
    let store: WorkspaceStore
    var onMutated: (() -> Void)?
    var onOpenAccounts: (() -> Void)?
    var onPickOrCreateItem: (() -> Void)?
    var loadedItemID: String?
    var styleDirty = false
    var itemControls: [NSControl] = []

    let kpiViews = MetricCardView(title: "累计播放量")
    let kpiEngage = MetricCardView(title: "累计赞/藏/评/转")
    let kpiRate = MetricCardView(title: "平均互动 / 完播率")
    let kpiRules = MetricCardView(title: "已沉淀规则与衍生选题")

    let seg = NSSegmentedControl(labels: ["数据与趋势", "假设对照表", "评论区挖选题", "风格与写作规则"], trackingMode: .selectOne, target: nil, action: nil)
    let tabContainer = NSView()
    let chartView = FunnelChartView()

    // Tab 0: Video Metrics
    let metricsTab = NSView()
    let metricPlatform = SoftPopupButton()
    let viewsField = SoftTextField()
    let ctrField = SoftTextField()
    let exit2sField = SoftTextField()
    let comp5sField = SoftTextField()
    let ret30sField = SoftTextField()
    let compFullField = SoftTextField()
    let avgSecField = SoftTextField()
    let dropSecField = SoftTextField()
    let retNoteField = SoftTextField()
    let metricsScroll: NSScrollView
    let metricsStack: NSStackView

    // Tab 1: Hypotheses
    let hypTab = NSView()
    let hypVarField = SoftTextField()
    let hypPredField = SoftTextField()
    let hypScroll: NSScrollView
    let hypStack: NSStackView

    // Tab 2: Comment Mining
    let commentTab = NSView()
    let commentInputScroll: NSScrollView
    let commentInputView: NSTextView
    let commentScroll: NSScrollView
    let commentStack: NSStackView

    // Tab 3: Style & Rules
    let styleTab = NSView()
    let styleNameField = SoftTextField()
    let styleToneField = SoftTextField()
    let styleOpenField = SoftTextField()
    let styleAvoidField = SoftTextField()
    let ruleNameField = SoftTextField()
    let ruleTextField = SoftTextField()
    let ruleEvidenceField = SoftTextField()
    let rulesScroll: NSScrollView
    let rulesStack: NSStackView

    init(store: WorkspaceStore) {
        self.store = store
        (metricsScroll, metricsStack) = PanelUI.makeScrollStack(spacing: 6)
        (hypScroll, hypStack) = PanelUI.makeScrollStack(spacing: 6)
        (commentInputScroll, commentInputView) = PanelUI.makeTextView(editable: true, font: .systemFont(ofSize: 13))
        (commentScroll, commentStack) = PanelUI.makeScrollStack(spacing: 6)
        (rulesScroll, rulesStack) = PanelUI.makeScrollStack(spacing: 6)
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func buildUI() {
        let kpiRow = NSStackView(views: [kpiViews, kpiEngage, kpiRate, kpiRules])
        kpiRow.orientation = .horizontal
        kpiRow.distribution = .fillEqually
        kpiRow.spacing = 12
        kpiRow.translatesAutoresizingMaskIntoConstraints = false

        chartView.translatesAutoresizingMaskIntoConstraints = false

        seg.controlSize = .small
        seg.selectedSegment = 0
        seg.target = self
        seg.action = #selector(tabChanged)
        seg.translatesAutoresizingMaskIntoConstraints = false

        tabContainer.translatesAutoresizingMaskIntoConstraints = false
        buildMetricsTab()
        buildHypTab()
        buildCommentTab()
        buildStyleTab()
        [metricsTab, hypTab, commentTab, styleTab].forEach { PanelUI.pinFill($0, inside: tabContainer) }

        let openAccountsBtn = PanelUI.makeActionButton("分账号数据 →", target: self, action: #selector(openAccountsTapped))
        openAccountsBtn.controlSize = .small
        openAccountsBtn.translatesAutoresizingMaskIntoConstraints = false

        addSubview(kpiRow)
        addSubview(chartView)
        addSubview(seg)
        addSubview(openAccountsBtn)
        addSubview(tabContainer)
        NSLayoutConstraint.activate([
            kpiRow.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            kpiRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            kpiRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            kpiRow.heightAnchor.constraint(equalToConstant: 96),

            chartView.topAnchor.constraint(equalTo: kpiRow.bottomAnchor, constant: 10),
            chartView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            chartView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            chartView.heightAnchor.constraint(equalToConstant: 148),

            seg.topAnchor.constraint(equalTo: chartView.bottomAnchor, constant: 10),
            seg.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),

            openAccountsBtn.centerYAnchor.constraint(equalTo: seg.centerYAnchor),
            openAccountsBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            tabContainer.topAnchor.constraint(equalTo: seg.bottomAnchor, constant: 8),
            tabContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            tabContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            tabContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        showTab()
    }

    @objc func openAccountsTapped() {
        onOpenAccounts?()
    }

    func buildMetricsTab() {
        let card = PanelUI.makeCard()
        card.acceptedDropExtensions = ["csv", "tsv", "json"]
        card.onDropFileURL = { [weak self] url in
            guard let self else { return }
            let report = self.store.importVideoDataFile(at: url, defaultItemID: self.store.selectedID)
            self.onMutated?()
            self.reload()
            if !report.errors.isEmpty || report.unmatchedCount > 0 {
                let alert = NSAlert()
                alert.messageText = report.errors.isEmpty ? "部分记录未自动匹配" : "导入完成但存在警告"
                alert.informativeText = report.summaryText + (report.details.isEmpty ? "" : "\n\n" + report.details.prefix(8).joined(separator: "\n"))
                alert.runModal()
            }
        }
        metricPlatform.addItems(withTitles: PlatformSpecRegistry.supportedPlatforms)
        viewsField.placeholderString = "5600"
        ctrField.placeholderString = "6.5"
        exit2sField.placeholderString = "18"
        comp5sField.placeholderString = "68"
        ret30sField.placeholderString = "42"
        compFullField.placeholderString = "35"
        avgSecField.placeholderString = "28"
        dropSecField.placeholderString = "16"
        retNoteField.placeholderString = "例如：00:18 案例铺垫略长，下次提前展示结果对比图"

        let row1a = NSStackView(views: [
            PanelUI.makeFormField(label: "平台", control: metricPlatform),
            PanelUI.makeFormField(label: "播放量", control: viewsField),
            PanelUI.makeFormField(label: "封面点击率%", control: ctrField),
            PanelUI.makeFormField(label: "2s跳出%", control: exit2sField),
            PanelUI.makeFormField(label: "5s完播%", control: comp5sField),
        ])
        row1a.orientation = .horizontal
        row1a.distribution = .fillEqually
        row1a.spacing = 8
        row1a.translatesAutoresizingMaskIntoConstraints = false

        let row1b = NSStackView(views: [
            PanelUI.makeFormField(label: "30s留存%", control: ret30sField),
            PanelUI.makeFormField(label: "总完播%", control: compFullField),
            PanelUI.makeFormField(label: "均播(秒)", control: avgSecField),
            PanelUI.makeFormField(label: "掉线(秒)", control: dropSecField),
        ])
        row1b.orientation = .horizontal
        row1b.distribution = .fillEqually
        row1b.spacing = 8
        row1b.translatesAutoresizingMaskIntoConstraints = false

        let dropHint = PanelUI.makeCaption("💡 支持直接将 B站 / 抖音 / 小红书 / YouTube 导出的 .csv / .tsv / .json 文件拖拽至此卡片内导入", size: 11)
        dropHint.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        dropHint.translatesAutoresizingMaskIntoConstraints = false

        let noteFieldBox = PanelUI.makeFormField(label: "留存掉线归因笔记", control: retNoteField)
        noteFieldBox.setContentHuggingPriority(.init(1), for: .horizontal)
        noteFieldBox.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        retNoteField.setContentHuggingPriority(.init(1), for: .horizontal)
        noteFieldBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        let recordBtn = PanelUI.makeActionButton("记录指标", target: self, action: #selector(recordVideoMetricTapped), prominent: true)
        let csvBtn = PanelUI.makeActionButton("导入发布数据 CSV…", target: self, action: #selector(importCSVTapped))
        let accCsvBtn = PanelUI.makeActionButton("账号 CSV…", target: self, action: #selector(importAccountCSVTapped))
        let tmplBtn = PanelUI.makeActionButton("模板", target: self, action: #selector(exportTemplateTapped))
        [recordBtn, csvBtn, accCsvBtn, tmplBtn].forEach { $0.controlSize = .small }
        itemControls.append(contentsOf: [metricPlatform, viewsField, ctrField, exit2sField, comp5sField, ret30sField, compFullField, avgSecField, dropSecField, retNoteField, recordBtn])
        let row2 = NSStackView(views: [noteFieldBox, recordBtn, csvBtn, accCsvBtn, tmplBtn])
        row2.orientation = .horizontal
        row2.alignment = .bottom
        row2.spacing = 8
        row2.translatesAutoresizingMaskIntoConstraints = false

        metricsScroll.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row1a)
        card.addSubview(row1b)
        card.addSubview(row2)
        card.addSubview(dropHint)
        card.addSubview(metricsScroll)
        NSLayoutConstraint.activate([
            row1a.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            row1a.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            row1a.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            row1b.topAnchor.constraint(equalTo: row1a.bottomAnchor, constant: 8),
            row1b.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            row1b.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            row2.topAnchor.constraint(equalTo: row1b.bottomAnchor, constant: 8),
            row2.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            row2.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            dropHint.topAnchor.constraint(equalTo: row2.bottomAnchor, constant: 6),
            dropHint.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            dropHint.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            metricsScroll.topAnchor.constraint(equalTo: dropHint.bottomAnchor, constant: 8),
            metricsScroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            metricsScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            metricsScroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])
        PanelUI.pinFill(card, inside: metricsTab)
    }


    func showTab() {
        let tabs = [metricsTab, hypTab, commentTab, styleTab]
        for (i, t) in tabs.enumerated() { t.isHidden = (i != seg.selectedSegment) }
    }

    func reload() {
        let enabledRules = store.writingRules().filter { ($0["enabled"] as? Bool) ?? true }.count
        let convertedIdeas = store.commentInsights(for: nil).filter { $0.convertedItemID != nil }.count
        kpiRules.update(value: "\(enabledRules)", caption: "启用规则 • 评论转化选题 \(convertedIdeas) 条")

        guard let item = store.selectedItem else {
            clearForEmptySelection()
            reloadStyleAndRules()
            return
        }
        let itemSwitched = (loadedItemID != item.id)
        loadedItemID = item.id
        if itemSwitched {
            clearPendingDraftInputs()
        }
        itemControls.forEach { $0.isEnabled = true }
        commentInputView.isEditable = true

        let rows = store.metricsRows(for: item.id)
        let latestRows = store.deduplicatedCumulativeRows(for: item.id, latestPerPlatform: true)

        func sumInt(_ key: String) -> Int {
            latestRows.compactMap { (($0["values"] as? [String: Any])?[key] as? NSNumber)?.intValue }.reduce(0, +)
        }
        func avgDbl(_ key: String) -> Double? {
            let vals = rows.compactMap { (($0["values"] as? [String: Any])?[key] as? NSNumber)?.doubleValue }
            guard !vals.isEmpty else { return nil }
            return vals.reduce(0, +) / Double(vals.count)
        }

        let views = sumInt("views")
        let likes = sumInt("likes")
        let saves = sumInt("saves")
        let comments = sumInt("comments")
        let shares = sumInt("shares")
        let engagements = likes + saves + comments + shares
        let engRate = views > 0 ? Double(engagements) / Double(views) * 100.0 : 0.0

        kpiViews.update(value: PanelUI.formatMetricNumber(views), caption: rows.isEmpty ? "当前视频暂无快照（请导入 CSV 或录入）" : "当前内容 \(rows.count) 条快照")
        kpiEngage.update(value: PanelUI.formatMetricNumber(engagements), caption: "赞 \(PanelUI.formatMetricNumber(likes)) • 藏 \(PanelUI.formatMetricNumber(saves)) • 评 \(PanelUI.formatMetricNumber(comments)) • 转 \(PanelUI.formatMetricNumber(shares))")
        if rows.isEmpty {
            kpiRate.update(value: "0.0%", caption: "导入平台后台 CSV 后自动计算")
        } else if let comp = avgDbl("completionRate") {
            kpiRate.update(value: String(format: "%.1f%%", comp), caption: String(format: "平均完播率 • 互动率 %.1f%%", engRate))
        } else {
            kpiRate.update(value: String(format: "%.1f%%", engRate), caption: "综合互动率 (赞藏评转/播放)")
        }

        let latestCurve: [FunnelChartView.CurvePoint] = {
            for candidate in rows.reversed() {
                if let rawCurve = candidate["retentionCurve"] as? [[String: Any]], rawCurve.count >= 2 {
                    let pts = rawCurve.compactMap { d -> FunnelChartView.CurvePoint? in
                        guard let sec = (d["second"] as? NSNumber)?.doubleValue,
                              let ratio = (d["ratio"] as? NSNumber)?.doubleValue else { return nil }
                        return FunnelChartView.CurvePoint(second: sec, ratio: ratio)
                    }
                    if pts.count >= 2 { return pts }
                }
            }
            return []
        }()

        let hasFunnel = ["ctr", "twoSecExitRate", "fiveSecCompletion", "retention30s", "completionRate"].contains { avgDbl($0) != nil }
        if rows.isEmpty {
            chartView.curvePoints = []
            chartView.bars = []
            chartView.chartTitle = "「\(item.title)」暂无复盘指标"
            chartView.emptyNoticeText = "点击下方「导入发布数据 CSV…」或补录一条指标快照后自动绘制趋势图"
        } else if latestCurve.count >= 2 {
            chartView.chartTitle = "当前视频秒级留存曲线"
            chartView.curvePoints = latestCurve
            chartView.bars = []
        } else if hasFunnel {
            chartView.curvePoints = []
            chartView.chartTitle = "视频留存漏斗平均值"
            let specs: [(String, String, NSColor)] = [
                ("封面点击率", "ctr", .controlAccentColor),
                ("2s 跳出率", "twoSecExitRate", .systemOrange),
                ("5s 完播率", "fiveSecCompletion", .systemTeal),
                ("30s 留存", "retention30s", .systemIndigo),
                ("总完播率", "completionRate", .systemGreen),
            ]
            chartView.bars = specs.map { label, key, color in
                let v = avgDbl(key) ?? 0
                return FunnelChartView.BarPoint(label: label, value: v, displayText: String(format: "%.1f%%", v), color: color)
            }
        } else {
            chartView.curvePoints = []
            chartView.chartTitle = "当前内容各平台表现对比"
            let grouped = Dictionary(grouping: rows, by: { ($0["platform"] as? String) ?? "未知" })
            let platformTotals = grouped.map { plat, list -> (plat: String, views: Int, eng: Int) in
                let v = list.compactMap { (($0["values"] as? [String: Any])?["views"] as? NSNumber)?.intValue }.reduce(0, +)
                let e = list.compactMap { r -> Int in
                    let vals = r["values"] as? [String: Any] ?? [:]
                    return ["likes", "saves", "comments", "shares"].compactMap { (vals[$0] as? NSNumber)?.intValue }.reduce(0, +)
                }.reduce(0, +)
                return (plat, v, e)
            }.sorted { $0.views > $1.views }

            chartView.bars = platformTotals.prefix(6).map { entry in
                let pName = PanelUI.displayPlatformName(entry.plat)
                return FunnelChartView.BarPoint(
                    label: "\(pName) (互动\(PanelUI.formatMetricNumber(entry.eng, compact: true)))",
                    value: Double(entry.views),
                    displayText: PanelUI.formatMetricNumber(entry.views, compact: true),
                    color: PanelUI.platformColor(entry.plat)
                )
            }
        }

        // Metrics history cards
        metricsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let cohortCard = buildCohortReviewCard(for: item.id) {
            PanelUI.addFullWidthRow(cohortCard, to: metricsStack)
        }
        if rows.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "tablecells.badge.ellipsis", title: "「\(item.title)」暂无复盘数据", subtitle: "主接入路径：点击「导入发布数据 CSV…」或直接拖入平台后台导出的表格，也可在上方补录快照。", actionTitle: "导入发布数据 CSV…", target: self, action: #selector(importCSVTapped)), to: metricsStack)
        } else {
            for r in rows.reversed().prefix(25) {
                let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
                let vals = r["values"] as? [String: Any] ?? [:]
                let plat = r["platform"] as? String ?? "未知"
                let v = (vals["views"] as? NSNumber)?.intValue ?? 0
                let l = (vals["likes"] as? NSNumber)?.intValue ?? 0
                let s = (vals["saves"] as? NSNumber)?.intValue ?? 0
                let c = (vals["comments"] as? NSNumber)?.intValue ?? 0
                let sh = (vals["shares"] as? NSNumber)?.intValue ?? 0
                let when = String((r["observedAt"] as? String ?? "").prefix(10))
                let note = r["retentionNotes"] as? String ?? ""
                var summary = "播放 \(PanelUI.formatMetricNumber(v))  •  赞 \(PanelUI.formatMetricNumber(l))  •  藏 \(PanelUI.formatMetricNumber(s))  •  评 \(PanelUI.formatMetricNumber(c))  •  转 \(PanelUI.formatMetricNumber(sh))"
                if let ctr = (vals["ctr"] as? NSNumber)?.doubleValue { summary += String(format: "  •  点击率 %.1f%%", ctr) }
                if let r30 = (vals["retention30s"] as? NSNumber)?.doubleValue { summary += String(format: "  •  30s留存 %.1f%%", r30) }
                if let comp = (vals["completionRate"] as? NSNumber)?.doubleValue { summary += String(format: "  •  完播 %.1f%%", comp) }
                if let avg = (vals["avgWatchSec"] as? NSNumber)?.doubleValue { summary += String(format: "  •  均播 %.1fs", avg) }
                if let drop = (vals["dropOffTimeSec"] as? NSNumber)?.intValue { summary += "  •  掉线 \(drop)s" }
                if !note.isEmpty { summary += "  (\(note))" }

                let summaryLbl = PanelUI.makeCaption(summary, size: 12)
                summaryLbl.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                summaryLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)
                let whenLbl = PanelUI.makeInlineCaption(when.isEmpty ? "快照" : when, size: 11)
                let row = NSStackView(views: [
                    PillBadgeView(text: PanelUI.displayPlatformName(plat), tint: PanelUI.platformColor(plat)),
                    whenLbl,
                    summaryLbl,
                ])
                row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 8
                PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
                PanelUI.addFullWidthRow(card, to: metricsStack)
            }
        }

        // Hypotheses
        hypStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if item.hypotheses.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "flask", title: "暂无实验假设记录", subtitle: "在发布前写下你对钩子或封面的判断，发布后对照结果验证。", actionTitle: "记录第一条实验假设", target: self, action: #selector(focusHypInputTapped)), to: hypStack)
        } else {
            for (idx, h) in item.hypotheses.enumerated() {
                let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
                let tint: NSColor = h.verdict == "confirmed" ? .systemGreen : (h.verdict == "refuted" ? .systemRed : .systemOrange)
                let verdictText = h.verdict == "confirmed" ? "已证实" : (h.verdict == "refuted" ? "未达预期" : "待验证")
                let lbl = PanelUI.makeCaption("变量：\(h.variable) → 预期：\(h.prediction)\(h.outcome.isEmpty ? "" : " | 结论：\(h.outcome)")", size: 12)
                let okBtn = PanelUI.makeActionButton("验证成立", target: self, action: #selector(confirmHypTapped(_:)))
                okBtn.tag = idx
                let noBtn = PanelUI.makeActionButton("未达预期", target: self, action: #selector(refuteHypTapped(_:)))
                noBtn.tag = idx
                let row = NSStackView(views: [PillBadgeView(text: verdictText, tint: tint), lbl, NSView(), okBtn, noBtn])
                row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 6
                PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
                PanelUI.addFullWidthRow(card, to: hypStack)
            }
        }

        // Comment insights
        commentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let insights = store.commentInsights(for: item.id)
        if insights.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "bubble.left.and.bubble.right", title: "尚未提炼评论洞察", subtitle: "粘贴评论区观众质疑或提问后点击提炼，可直接转化成下一期视频选题。", actionTitle: "去粘贴观众评论", target: self, action: #selector(focusCommentInputTapped)), to: commentStack)
        } else {
            for (idx, ins) in insights.enumerated() {
                let card = PanelUI.makeCard(radius: 8)
                let btn = PanelUI.makeActionButton(ins.convertedItemID == nil ? "转为新选题" : "已转选题 ✓", target: self, action: #selector(convertCommentTapped(_:)), prominent: ins.convertedItemID == nil)
                btn.tag = idx
                btn.isEnabled = (ins.convertedItemID == nil)
                let row = NSStackView(views: [PillBadgeView(text: ins.category, tint: .systemIndigo), PanelUI.makeCaption(ins.text, size: 12), NSView(), btn])
                row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 8
                PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
                PanelUI.addFullWidthRow(card, to: commentStack)
            }
        }

        reloadStyleAndRules()
    }

    private func reloadStyleAndRules() {
        // Style & Rules
        let styles = store.styleCards()
        if let active = styles.first(where: { ($0["id"] as? String) == store.activeStyleID() }) ?? styles.first {
            if !PanelUI.isEditing(styleNameField) {
                styleNameField.stringValue = active["name"] as? String ?? ""
            }
            if !PanelUI.isEditing(styleToneField) {
                styleToneField.stringValue = active["tone"] as? String ?? ""
            }
            if !PanelUI.isEditing(styleOpenField) {
                styleOpenField.stringValue = (active["opening"] as? String) ?? (active["openingPreference"] as? String) ?? ""
            }
            if !PanelUI.isEditing(styleAvoidField) {
                let avoidArr = (active["avoid"] as? [String]) ?? (active["forbiddenPhrases"] as? [String]) ?? []
                styleAvoidField.stringValue = avoidArr.joined(separator: ", ")
            }
            styleDirty = false
        }
        rulesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (idx, r) in store.writingRules().enumerated() {
            let enabled = r["enabled"] as? Bool ?? true
            let card = PanelUI.makeCard(radius: 8)
            let btn = NSButton(checkboxWithTitle: "[\(r["name"] as? String ?? "规则")] \(r["rule"] as? String ?? "")", target: self, action: #selector(toggleRuleTapped(_:)))
            btn.state = enabled ? .on : .off
            btn.tag = idx
            btn.font = .systemFont(ofSize: 12)
            btn.lineBreakMode = .byTruncatingTail
            btn.setContentCompressionResistancePriority(.init(249), for: .horizontal)
            PanelUI.pin(btn, inside: card, insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            PanelUI.addFullWidthRow(card, to: rulesStack)
        }
    }

}
