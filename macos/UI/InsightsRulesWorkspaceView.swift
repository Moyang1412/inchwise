import AppKit

final class InsightsRulesWorkspaceView: NSView, NSTextFieldDelegate {
    let store: WorkspaceStore
    var onMutated: (() -> Void)?
    var onOpenAccounts: (() -> Void)?
    var onPickOrCreateItem: (() -> Void)?
    var onBackToOverview: (() -> Void)?
    var onRecordData: ((NSView) -> Void)?
    var onOpenFollowUp: ((String) -> Void)?
    var beforeCreatingFollowUp: ((@escaping () -> Void) -> Void)?
    var loadedItemID: String?
    var cohortTask: Task<Void, Never>?
    var styleDirty = false
    let styleSaveFeedback = PanelUI.makeCaption("")
    var itemControls: [NSControl] = []

    let kpiViews = MetricCardView(title: "累计播放量")
    let kpiEngage = MetricCardView(title: "累计赞/藏/评/转")
    let kpiRate = MetricCardView(title: "平均互动 / 完播率")

    let seg = NSSegmentedControl(labels: ["数据与趋势", "假设对照表", "评论区挖选题", "风格与写作规则"], trackingMode: .selectOne, target: nil, action: nil)
    let tabContainer = NSView()
    let chartView = FunnelChartView()

    // Tab 0: Video Metrics
    let metricsTab = NSView()
    let manualMetricForm = NSStackView()
    let detailedMetricFields = NSStackView()
    var metricDrafts: [String: (platform: String, values: [String], observedAt: Date)] = [:]
    let metricObservedAt = NSDatePicker()
    var metricFields: [NSTextField] { [viewsField, ctrField, exit2sField, comp5sField, ret30sField, compFullField, avgSecField, dropSecField, retNoteField] }
    lazy var conclusionButton = PanelUI.makeActionButton("写复盘结论…", target: self, action: #selector(editPostReviewConclusion), prominent: true)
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
        (commentInputScroll, commentInputView) = PanelUI.makeTextView()
        (commentScroll, commentStack) = PanelUI.makeScrollStack(spacing: 6)
        (rulesScroll, rulesStack) = PanelUI.makeScrollStack(spacing: 6)
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func buildUI() {
        let kpiRow = NSStackView(views: [kpiViews, kpiEngage, kpiRate])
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

        let back = PanelUI.makeActionButton("返回总览", target: self, action: #selector(backToOverviewTapped))
        let record = PanelUI.makeActionButton("数据选项…", target: self, action: #selector(recordDataTapped(_:)))
        let actions = NSStackView(views: [back, NSView(), record, conclusionButton])
        actions.spacing = 8
        actions.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        PanelUI.pin(content, inside: self, insets: PanelUI.overviewInsets, maximumWidth: PanelUI.overviewWidth)
        content.addSubview(actions)
        content.addSubview(kpiRow)
        content.addSubview(chartView)
        content.addSubview(seg)
        content.addSubview(openAccountsBtn)
        content.addSubview(tabContainer)
        NSLayoutConstraint.activate([
            actions.topAnchor.constraint(equalTo: content.topAnchor, constant: 4),
            actions.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 4),
            actions.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -4),
            kpiRow.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: 8),
            kpiRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 4),
            kpiRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -4),
            kpiRow.heightAnchor.constraint(equalToConstant: 64),

            chartView.topAnchor.constraint(equalTo: kpiRow.bottomAnchor, constant: 10),
            chartView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 4),
            chartView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -4),
            chartView.heightAnchor.constraint(equalToConstant: 148),

            seg.topAnchor.constraint(equalTo: chartView.bottomAnchor, constant: 10),
            seg.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 4),

            openAccountsBtn.centerYAnchor.constraint(equalTo: seg.centerYAnchor),
            openAccountsBtn.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -4),

            tabContainer.topAnchor.constraint(equalTo: seg.bottomAnchor, constant: 8),
            tabContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 4),
            tabContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -4),
            tabContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4),
        ])
        showTab()
    }

    @objc func openAccountsTapped() {
        onOpenAccounts?()
    }

    @objc private func backToOverviewTapped() { onBackToOverview?() }
    @objc private func recordDataTapped(_ sender: NSButton) { onRecordData?(sender) }

    func focusManualMetricEntry() {
        guard store.selectedItem != nil else { return }
        seg.selectedSegment = 0
        showTab()
        if manualMetricForm.isHidden, metricDrafts[loadedItemID ?? ""] == nil { metricObservedAt.dateValue = Date() }
        manualMetricForm.isHidden = false
        window?.makeFirstResponder(viewsField)
    }

    func buildMetricsTab() {
        let card = PanelUI.makeCard()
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
            PanelUI.makeFormField(label: "总完播%", control: compFullField),
        ])
        row1a.orientation = .horizontal
        row1a.distribution = .fillEqually
        row1a.spacing = 8
        row1a.translatesAutoresizingMaskIntoConstraints = false

        let row1b = NSStackView(views: [
            PanelUI.makeFormField(label: "2 秒跳出率 %", control: exit2sField),
            PanelUI.makeFormField(label: "5 秒完播率 %", control: comp5sField),
            PanelUI.makeFormField(label: "30 秒留存率 %", control: ret30sField),
            PanelUI.makeFormField(label: "均播(秒)", control: avgSecField),
            PanelUI.makeFormField(label: "掉线(秒)", control: dropSecField),
        ])
        row1b.orientation = .horizontal
        row1b.distribution = .fillEqually
        row1b.spacing = 8
        row1b.translatesAutoresizingMaskIntoConstraints = false


        let noteFieldBox = PanelUI.makeFormField(label: "留存掉线归因笔记", control: retNoteField)
        noteFieldBox.setContentHuggingPriority(.init(1), for: .horizontal)
        noteFieldBox.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        retNoteField.setContentHuggingPriority(.init(1), for: .horizontal)
        noteFieldBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        let recordBtn = PanelUI.makeActionButton("记录指标", target: self, action: #selector(recordVideoMetricTapped))
        recordBtn.controlSize = .small
        itemControls.append(contentsOf: [metricPlatform, viewsField, ctrField, exit2sField, comp5sField, ret30sField, compFullField, avgSecField, dropSecField, retNoteField, recordBtn])
        let details = PanelUI.makeActionButton("展开详细指标…", target: self, action: #selector(toggleDetailedMetricFields(_:)))
        let row2 = NSStackView(views: [details, NSView(), recordBtn])
        row2.orientation = .horizontal
        row2.alignment = .bottom
        row2.spacing = 8
        row2.translatesAutoresizingMaskIntoConstraints = false

        manualMetricForm.orientation = .vertical
        manualMetricForm.alignment = .width
        manualMetricForm.spacing = 8
        metricObservedAt.datePickerElements = [.yearMonthDay, .hourMinute]
        metricObservedAt.datePickerStyle = .textFieldAndStepper
        metricObservedAt.setAccessibilityLabel("采样时间（本地时间）")
        let observationRow = NSStackView(views: [PanelUI.makeFormField(label: "采样时间（本地时间）", control: metricObservedAt), NSView()])
        detailedMetricFields.orientation = .vertical
        detailedMetricFields.alignment = .width
        detailedMetricFields.spacing = 8
        [row1b, noteFieldBox].forEach { detailedMetricFields.addArrangedSubview($0) }
        detailedMetricFields.isHidden = true
        [observationRow, row1a, detailedMetricFields, row2].forEach { manualMetricForm.addArrangedSubview($0) }
        manualMetricForm.isHidden = true
        let layout = NSStackView(views: [manualMetricForm, metricsScroll])
        layout.orientation = .vertical
        layout.alignment = .width
        layout.spacing = 8
        PanelUI.pin(layout, inside: card, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        PanelUI.pinFill(card, inside: metricsTab)
    }

    @objc private func toggleDetailedMetricFields(_ sender: NSButton) {
        detailedMetricFields.isHidden.toggle()
        sender.title = detailedMetricFields.isHidden ? "展开详细指标…" : "收起详细指标"
    }


    func showTab() {
        let tabs = [metricsTab, hypTab, commentTab, styleTab]
        for (i, t) in tabs.enumerated() { t.isHidden = (i != seg.selectedSegment) }
    }

    func reload() {
        guard let item = store.selectedItem else {
            cancelCohortReview()
            clearForEmptySelection()
            reloadStyleAndRules()
            return
        }
        let itemSwitched = (loadedItemID != item.id)
        loadedItemID = item.id
        if itemSwitched {
            clearPendingDraftInputs()
            manualMetricForm.isHidden = true
            metricObservedAt.dateValue = Date()
            if let draft = metricDrafts[item.id] {
                metricPlatform.selectItem(withTitle: draft.platform)
                metricObservedAt.dateValue = draft.observedAt
                for (field, value) in zip(metricFields, draft.values) { field.stringValue = value }
            } else if let platform = item.platform, metricPlatform.itemTitles.contains(platform) {
                metricPlatform.selectItem(withTitle: platform)
            } else {
                metricPlatform.selectItem(at: 0)
            }
        }
        PanelUI.setItemControls(itemControls + [conclusionButton], hasSelection: true)
        conclusionButton.title = store.postReviewConclusion(itemID: item.id).isEmpty ? "写复盘结论…" : "查看或编辑结论…"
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

        func hasLatestValue(_ key: String) -> Bool {
            latestRows.contains { ($0["values"] as? [String: Any])?[key] is NSNumber }
        }
        let hasEngagement = ["likes", "saves", "comments", "shares"].contains(where: hasLatestValue)
        let completeEngagement = !latestRows.isEmpty && latestRows.allSatisfy { row in
            ["views", "likes", "saves", "comments", "shares"].allSatisfy { (row["values"] as? [String: Any])?[$0] is NSNumber }
        }
        func latestText(_ key: String, _ value: Int) -> String { hasLatestValue(key) ? PanelUI.formatMetricNumber(value) : "—" }
        kpiViews.update(value: latestText("views", views), caption: rows.isEmpty ? "当前视频暂无快照" : "各平台最新累计样本")
        kpiEngage.update(value: hasEngagement ? PanelUI.formatMetricNumber(engagements) : "—", caption: "赞 \(latestText("likes", likes)) · 藏 \(latestText("saves", saves)) · 评 \(latestText("comments", comments)) · 转 \(latestText("shares", shares))")
        if rows.isEmpty {
            kpiRate.update(value: "—", caption: "暂无样本")
        } else if let comp = avgDbl("completionRate") {
            kpiRate.update(value: String(format: "%.1f%%", comp), caption: completeEngagement && views > 0 ? String(format: "平均完播率 · 互动率 %.1f%%", engRate) : "平均完播率 · 互动样本不全")
        } else if completeEngagement && views > 0 {
            kpiRate.update(value: String(format: "%.1f%%", engRate), caption: "综合互动率（赞藏评转 ÷ 播放）")
        } else {
            kpiRate.update(value: "—", caption: "互动或完播样本不足")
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
            chartView.emptyNoticeText = "这条作品暂无历史快照。可在复盘首页查看账号最近作品。"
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
            chartView.bars = specs.compactMap { label, key, color in
                guard let v = avgDbl(key) else { return nil }
                return FunnelChartView.BarPoint(label: label, value: v, displayText: String(format: "%.1f%%", v), color: color)
            }
        } else {
            chartView.curvePoints = []
            chartView.chartTitle = "当前内容各平台表现对比"
            let platformTotals = latestRows.compactMap { row -> (plat: String, views: Int)? in
                guard let views = (row["values"] as? [String: Any])?["views"] as? NSNumber else { return nil }
                return (row["platform"] as? String ?? "未知", views.intValue)
            }.sorted { $0.views > $1.views }

            chartView.bars = platformTotals.prefix(6).map { entry in
                let pName = PanelUI.displayPlatformName(entry.plat)
                return FunnelChartView.BarPoint(
                    label: pName,
                    value: Double(entry.views),
                    displayText: PanelUI.formatMetricNumber(entry.views, compact: true),
                    color: .controlAccentColor
                )
            }
        }

        // Metrics history cards
        metricsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        loadCohortReview(for: item.id)
        if rows.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeCaption("暂无历史作品快照。"), to: metricsStack)
        } else {
            for r in rows.reversed().prefix(25) {
                let card = PanelUI.makeCard(filled: false)
                let vals = r["values"] as? [String: Any] ?? [:]
                let plat = r["platform"] as? String ?? "未知"
                func metricText(_ key: String) -> String {
                    (vals[key] as? NSNumber).map { PanelUI.formatMetricNumber($0.intValue) } ?? "—"
                }
                let when = String((r["observedAt"] as? String ?? "").prefix(10))
                let note = r["retentionNotes"] as? String ?? ""
                var summary = "播放 \(metricText("views")) · 赞 \(metricText("likes")) · 藏 \(metricText("saves")) · 评 \(metricText("comments")) · 转 \(metricText("shares"))"
                if let ctr = (vals["ctr"] as? NSNumber)?.doubleValue { summary += String(format: " · 点击率 %.1f%%", ctr) }
                if let r30 = (vals["retention30s"] as? NSNumber)?.doubleValue { summary += String(format: " · 30 秒留存 %.1f%%", r30) }
                if let comp = (vals["completionRate"] as? NSNumber)?.doubleValue { summary += String(format: " · 完播 %.1f%%", comp) }
                if let avg = (vals["avgWatchSec"] as? NSNumber)?.doubleValue { summary += String(format: " · 均播 %.1fs", avg) }
                if let drop = (vals["dropOffTimeSec"] as? NSNumber)?.intValue { summary += " · 掉线 \(drop)s" }
                if !note.isEmpty { summary += "  (\(note))" }

                let summaryLbl = PanelUI.makeCaption(summary, size: 12)
                summaryLbl.font = ThemeTokens.Typography.secondaryDigits
                summaryLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)
                let whenLbl = PanelUI.makeInlineCaption(when.isEmpty ? "快照" : when, size: 11)
                let row = NSStackView(views: [
                    StatusDotLabel(text: PanelUI.displayPlatformName(plat), tint: PanelUI.platformColor(plat), dotSize: 6),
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
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "flask", title: "暂无实验假设记录", subtitle: "在发布前写下你对钩子或封面的判断，发布后对照结果验证。", actionTitle: "记录第一条实验假设", target: self, action: #selector(focusHypInputTapped), actionProminent: false), to: hypStack)
        } else {
            for (idx, h) in item.hypotheses.enumerated() {
                let card = PanelUI.makeCard(filled: false)
                let tint: NSColor = h.verdict == "confirmed" ? .systemGreen : (h.verdict == "refuted" ? .systemRed : .systemOrange)
                let verdictText = h.verdict == "confirmed" ? "已证实" : (h.verdict == "refuted" ? "未达预期" : "待验证")
                let lbl = PanelUI.makeCaption("变量：\(h.variable) → 预期：\(h.prediction)\(h.outcome.isEmpty ? "" : " | 结论：\(h.outcome)")", size: 12)
                let okBtn = PanelUI.makeInlineButton("验证成立", target: self, action: #selector(confirmHypTapped(_:)))
                okBtn.tag = idx
                let noBtn = PanelUI.makeInlineButton("未达预期", target: self, action: #selector(refuteHypTapped(_:)))
                noBtn.tag = idx
                let row = NSStackView(views: [StatusDotLabel(text: verdictText, tint: tint), lbl, NSView(), okBtn, noBtn])
                card.revealOnHover([okBtn, noBtn])
                row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 6
                PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
                PanelUI.addFullWidthRow(card, to: hypStack)
            }
        }

        // Comment insights
        commentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let insights = store.commentInsights(for: item.id)
        if insights.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "bubble.left.and.bubble.right", title: "尚未提炼评论洞察", subtitle: "粘贴评论区观众质疑或提问后点击提炼，可直接转化成下一期视频选题。", actionTitle: "去粘贴观众评论", target: self, action: #selector(focusCommentInputTapped), actionProminent: false), to: commentStack)
        } else {
            for (idx, ins) in insights.enumerated() {
                let card = PanelUI.makeCard(filled: false)
                let btn = PanelUI.makeInlineButton(ins.convertedItemID == nil ? "转为新选题" : "已转选题", target: self, action: #selector(convertCommentTapped(_:)))
                btn.tag = idx
                btn.isEnabled = (ins.convertedItemID == nil)
                if btn.isEnabled { card.revealOnHover([btn]) }
                let row = NSStackView(views: [PillBadgeView(text: ins.category, tint: .systemIndigo), PanelUI.makeCaption(ins.text, size: 12), NSView(), btn])
                row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 8
                PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
                PanelUI.addFullWidthRow(card, to: commentStack)
            }
        }

        reloadStyleAndRules()
    }

    func discardStyleEdits() {
        styleDirty = false
        styleSaveFeedback.stringValue = ""
        [styleNameField, styleToneField, styleOpenField, styleAvoidField].forEach { $0.stringValue = "" }
        reloadStyleAndRules()
    }

    private func reloadStyleAndRules() {
        // Style & Rules
        let styles = store.styleCards()
        if !styleDirty, let active = styles.first(where: { ($0["id"] as? String) == store.activeStyleID() }) ?? styles.first {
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
        }
        rulesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (idx, r) in store.writingRules().enumerated() {
            let enabled = r["enabled"] as? Bool ?? true
            let card = PanelUI.makeCard(filled: false)
            let btn = NSButton(checkboxWithTitle: "[\(r["name"] as? String ?? "规则")] \(r["rule"] as? String ?? "")", target: self, action: #selector(toggleRuleTapped(_:)))
            btn.state = enabled ? .on : .off
            btn.tag = idx
            btn.font = ThemeTokens.Typography.secondary
            btn.lineBreakMode = .byTruncatingTail
            btn.setContentCompressionResistancePriority(.init(249), for: .horizontal)
            PanelUI.pin(btn, inside: card, insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            PanelUI.addFullWidthRow(card, to: rulesStack)
        }
    }

}
