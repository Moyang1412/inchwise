import AppKit

extension InsightsRulesWorkspaceView {
    func buildHypTab() {
        let card = PanelUI.makeCard()
        let title = PanelUI.makeSectionTitle("选题与包装实验假设对照表")
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        title.translatesAutoresizingMaskIntoConstraints = false
        hypVarField.placeholderString = "实验变量（如：前 3 秒去掉片头动画）"
        hypPredField.placeholderString = "预期结果（如：2s 跳出下降 8%）"
        let addBtn = PanelUI.makeActionButton("记录假设", target: self, action: #selector(addHypTapped), prominent: true)
        addBtn.controlSize = .small
        itemControls.append(contentsOf: [hypVarField, hypPredField, addBtn])
        let composer = NSStackView(views: [
            PanelUI.makeFormField(label: "实验变量", control: hypVarField),
            PanelUI.makeFormField(label: "预期指标变化", control: hypPredField),
            addBtn,
        ])
        composer.orientation = .horizontal
        composer.alignment = .bottom
        composer.spacing = 8
        composer.translatesAutoresizingMaskIntoConstraints = false
        hypScroll.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(title); card.addSubview(composer); card.addSubview(hypScroll)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            title.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),
            composer.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            composer.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            composer.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            hypScroll.topAnchor.constraint(equalTo: composer.bottomAnchor, constant: 10),
            hypScroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            hypScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            hypScroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])
        PanelUI.pinFill(card, inside: hypTab)
    }

    func buildCommentTab() {
        let card = PanelUI.makeCard()
        let title = PanelUI.makeSectionTitle("粘贴评论区原话（每行一条），自动提炼观众误区并转为新选题")
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        title.translatesAutoresizingMaskIntoConstraints = false
        commentInputScroll.translatesAutoresizingMaskIntoConstraints = false
        let analyzeBtn = PanelUI.makeActionButton("提炼高频疑问与新选题", target: self, action: #selector(analyzeCommentsTapped), prominent: true)
        analyzeBtn.controlSize = .small
        itemControls.append(analyzeBtn)
        analyzeBtn.translatesAutoresizingMaskIntoConstraints = false
        commentScroll.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(title); card.addSubview(commentInputScroll); card.addSubview(analyzeBtn); card.addSubview(commentScroll)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            title.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),
            commentInputScroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            commentInputScroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            commentInputScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            commentInputScroll.heightAnchor.constraint(equalToConstant: 80),
            analyzeBtn.topAnchor.constraint(equalTo: commentInputScroll.bottomAnchor, constant: 8),
            analyzeBtn.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            commentScroll.topAnchor.constraint(equalTo: analyzeBtn.bottomAnchor, constant: 10),
            commentScroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            commentScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            commentScroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])
        PanelUI.pinFill(card, inside: commentTab)
    }

    func buildStyleTab() {
        let left = PanelUI.makeCard()
        let lTitle = PanelUI.makeSectionTitle("当前风格卡")
        lTitle.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        styleNameField.placeholderString = "风格卡名称"
        styleToneField.placeholderString = "语气与表达密度"
        styleOpenField.placeholderString = "开头策略"
        styleAvoidField.placeholderString = "禁用词（逗号分隔）"
        [styleNameField, styleToneField, styleOpenField, styleAvoidField].forEach { $0.delegate = self }
        let saveStyleBtn = PanelUI.makeActionButton("保存风格卡", target: self, action: #selector(saveStyleTapped), prominent: true)
        saveStyleBtn.controlSize = .small
        let lStack = NSStackView(views: [
            lTitle,
            PanelUI.makeFormField(label: "名称", control: styleNameField),
            PanelUI.makeFormField(label: "语气与节奏", control: styleToneField),
            PanelUI.makeFormField(label: "开头策略", control: styleOpenField),
            PanelUI.makeFormField(label: "禁用套话", control: styleAvoidField),
            saveStyleBtn,
            NSView(),
        ])
        lStack.orientation = .vertical
        lStack.alignment = .leading
        lStack.spacing = 8
        lStack.arrangedSubviews.forEach { if $0 is SoftTextField || $0.subviews.count >= 2 { $0.widthAnchor.constraint(equalTo: lStack.widthAnchor).isActive = true } }
        PanelUI.pin(lStack, inside: left, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))

        let right = PanelUI.makeCard()
        let rTitle = PanelUI.makeSectionTitle("沉淀写作规则（可逐条启用/停用）")
        rTitle.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        rTitle.translatesAutoresizingMaskIntoConstraints = false
        ruleNameField.placeholderString = "规则名"
        ruleTextField.placeholderString = "硬规则（生成脚本注入）"
        ruleEvidenceField.placeholderString = "复盘依据"
        let addRuleBtn = PanelUI.makeActionButton("添加规则", target: self, action: #selector(addRuleTapped), prominent: true)
        addRuleBtn.controlSize = .small
        let ruleComposer = NSStackView(views: [
            PanelUI.makeFormField(label: "名称", control: ruleNameField),
            PanelUI.makeFormField(label: "硬规则", control: ruleTextField),
            PanelUI.makeFormField(label: "依据", control: ruleEvidenceField),
            addRuleBtn,
        ])
        ruleComposer.orientation = .horizontal
        ruleComposer.alignment = .bottom
        ruleComposer.spacing = 6
        ruleComposer.translatesAutoresizingMaskIntoConstraints = false
        rulesScroll.translatesAutoresizingMaskIntoConstraints = false
        right.addSubview(rTitle); right.addSubview(ruleComposer); right.addSubview(rulesScroll)
        NSLayoutConstraint.activate([
            rTitle.topAnchor.constraint(equalTo: right.topAnchor, constant: 12),
            rTitle.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 12),
            rTitle.trailingAnchor.constraint(lessThanOrEqualTo: right.trailingAnchor, constant: -12),
            ruleComposer.topAnchor.constraint(equalTo: rTitle.bottomAnchor, constant: 8),
            ruleComposer.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 12),
            ruleComposer.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -12),
            rulesScroll.topAnchor.constraint(equalTo: ruleComposer.bottomAnchor, constant: 10),
            rulesScroll.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 12),
            rulesScroll.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -12),
            rulesScroll.bottomAnchor.constraint(equalTo: right.bottomAnchor, constant: -12),
        ])

        left.translatesAutoresizingMaskIntoConstraints = false
        right.translatesAutoresizingMaskIntoConstraints = false
        styleTab.addSubview(left); styleTab.addSubview(right)
        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: styleTab.topAnchor),
            left.leadingAnchor.constraint(equalTo: styleTab.leadingAnchor),
            left.bottomAnchor.constraint(equalTo: styleTab.bottomAnchor),
            right.topAnchor.constraint(equalTo: styleTab.topAnchor),
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 12),
            right.trailingAnchor.constraint(equalTo: styleTab.trailingAnchor),
            right.bottomAnchor.constraint(equalTo: styleTab.bottomAnchor),
            left.widthAnchor.constraint(equalTo: right.widthAnchor, multiplier: 0.78),
        ])
    }


    func controlTextDidChange(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField else { return }
        if tf === styleNameField || tf === styleToneField || tf === styleOpenField || tf === styleAvoidField {
            styleDirty = true
        }
    }

    func commitPendingEdits() {
        if styleDirty {
            let anyStyleText = [styleNameField, styleToneField, styleOpenField, styleAvoidField]
                .contains { !$0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if anyStyleText {
                store.saveStyleCard(name: styleNameField.stringValue, summary: "口播深度创作卡", tone: styleToneField.stringValue, opening: styleOpenField.stringValue, avoidCSV: styleAvoidField.stringValue)
            }
            styleDirty = false
        }

        let metricFields = [viewsField, ctrField, exit2sField, comp5sField, ret30sField, compFullField, avgSecField, dropSecField, retNoteField]
        let hasPendingMetric = metricFields.contains { !$0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if hasPendingMetric, let targetID = loadedItemID ?? store.selectedID {
            _ = collectAndRecordMetric(for: targetID, silentIfEmpty: true)
        }
    }

    @discardableResult
    private func collectAndRecordMetric(for targetID: String?, silentIfEmpty: Bool) -> Bool {
        let plat = metricPlatform.titleOfSelectedItem ?? "B站"
        let dropSec = VideoDataIngestEngine.parsePercentOrNumber(dropSecField.stringValue).map { Int($0.rounded()) }
        let ints: [String: Int?] = [
            "views": VideoDataIngestEngine.parseCleanInt(viewsField.stringValue),
            "dropOffTimeSec": dropSec,
        ]
        let doubles: [String: Double?] = [
            "ctr": VideoDataIngestEngine.parsePercentOrNumber(ctrField.stringValue),
            "twoSecExitRate": VideoDataIngestEngine.parsePercentOrNumber(exit2sField.stringValue),
            "fiveSecCompletion": VideoDataIngestEngine.parsePercentOrNumber(comp5sField.stringValue),
            "retention30s": VideoDataIngestEngine.parsePercentOrNumber(ret30sField.stringValue),
            "completionRate": VideoDataIngestEngine.parsePercentOrNumber(compFullField.stringValue),
            "avgWatchSec": VideoDataIngestEngine.parsePercentOrNumber(avgSecField.stringValue),
        ]
        let notes = retNoteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let anyParsed = ints.values.contains(where: { $0 != nil }) || doubles.values.contains(where: { $0 != nil }) || !notes.isEmpty
        guard anyParsed else {
            if !silentIfEmpty {
                store.errorMessage = "请至少填写一项有效的复盘指标（支持带 % 或秒数）后再记录"
            }
            return false
        }
        _ = store.recordVideoMetric(itemID: targetID, platform: plat, intValues: ints, doubleValues: doubles, variantID: nil, retentionNotes: notes)
        [viewsField, ctrField, exit2sField, comp5sField, ret30sField, compFullField, avgSecField, dropSecField, retNoteField].forEach { $0.stringValue = "" }
        return true
    }

    @objc func tabChanged() {
        commitPendingEdits()
        showTab()
        reload()
    }

    @objc func recordVideoMetricTapped() {
        _ = collectAndRecordMetric(for: store.selectedID, silentIfEmpty: false)
        onMutated?()
        reload()
    }

    @objc func importCSVTapped() {
        let panel = NSOpenPanel()
        panel.title = "选择平台导出的发布数据（CSV / JSON）"
        panel.canChooseFiles = true
        panel.allowedContentTypes = []
        if panel.runModal() == .OK, let url = panel.url {
            let report = store.importVideoDataFile(at: url, defaultItemID: store.selectedID)
            onMutated?()
            reload()
            if !report.errors.isEmpty || report.unmatchedCount > 0 {
                let alert = NSAlert()
                alert.messageText = report.errors.isEmpty ? "部分记录未自动匹配" : "导入完成但存在警告"
                alert.informativeText = report.summaryText + (report.details.isEmpty ? "" : "\n\n" + report.details.prefix(8).joined(separator: "\n"))
                alert.runModal()
            }
        }
    }

    @objc func importAccountCSVTapped() {
        let controller = AccountCSVImportPanelController(store: store)
        if controller.runModal(over: window) {
            onMutated?()
            reload()
        }
    }

    @objc func exportTemplateTapped() {
        let jsonText = store.exportIngestTemplateJSON(itemID: store.selectedID)
        let panel = NSSavePanel()
        panel.title = "导出复盘数据导入模板"
        panel.nameFieldStringValue = "video-data-template.json"
        if panel.runModal() == .OK, let url = panel.url {
            try? jsonText.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    @objc func addHypTapped() {
        guard let item = store.selectedItem else { return }
        let v = hypVarField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        store.addHypothesis(itemID: item.id, variable: v, prediction: hypPredField.stringValue)
        hypVarField.stringValue = ""
        hypPredField.stringValue = ""
        onMutated?()
        reload()
    }

    @objc func confirmHypTapped(_ sender: NSButton) {
        guard let item = store.selectedItem, sender.tag < item.hypotheses.count else { return }
        store.updateHypothesisOutcome(itemID: item.id, hypothesisID: item.hypotheses[sender.tag].id, outcome: "数据表现符合预期", verdict: "confirmed")
        onMutated?()
        reload()
    }

    @objc func refuteHypTapped(_ sender: NSButton) {
        guard let item = store.selectedItem, sender.tag < item.hypotheses.count else { return }
        store.updateHypothesisOutcome(itemID: item.id, hypothesisID: item.hypotheses[sender.tag].id, outcome: "未达预期，需调整变量", verdict: "refuted")
        onMutated?()
        reload()
    }

    @objc func analyzeCommentsTapped() {
        _ = store.analyzeComments(rawText: commentInputView.string, sourceItemID: store.selectedID)
        onMutated?()
        reload()
    }

    @objc func convertCommentTapped(_ sender: NSButton) {
        let insights = store.commentInsights(for: store.selectedID)
        guard sender.tag < insights.count else { return }
        let ins = insights[sender.tag]
        _ = store.convertCommentInsightToIdea(insightID: ins.id, text: ins.text, sourceItemID: store.selectedID)
        onMutated?()
        reload()
    }

    @objc func saveStyleTapped() {
        store.saveStyleCard(name: styleNameField.stringValue, summary: "口播深度创作卡", tone: styleToneField.stringValue, opening: styleOpenField.stringValue, avoidCSV: styleAvoidField.stringValue)
        styleDirty = false
        onMutated?()
        reload()
    }

    @objc func addRuleTapped() {
        let n = ruleNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = ruleTextField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !t.isEmpty else { return }
        store.addWritingRule(name: n, rule: t, evidence: ruleEvidenceField.stringValue)
        ruleNameField.stringValue = ""
        ruleTextField.stringValue = ""
        ruleEvidenceField.stringValue = ""
        onMutated?()
        reload()
    }

    @objc func toggleRuleTapped(_ sender: NSButton) {
        let rules = store.writingRules()
        guard sender.tag < rules.count, let id = rules[sender.tag]["id"] as? String else { return }
        store.toggleWritingRule(id: id)
        onMutated?()
        reload()
    }

    func clearPendingDraftInputs() {
        [viewsField, ctrField, exit2sField, comp5sField, ret30sField, compFullField, avgSecField, dropSecField, retNoteField, hypVarField, hypPredField].forEach {
            $0.stringValue = ""
        }
        commentInputView.string = ""
    }

    func clearForEmptySelection() {
        loadedItemID = nil
        clearPendingDraftInputs()
        itemControls.forEach { $0.isEnabled = false }
        commentInputView.isEditable = false

        kpiViews.update(value: "—", caption: "未选中内容条目")
        kpiEngage.update(value: "—", caption: "选择一条内容后汇总赞/藏/评/转")
        kpiRate.update(value: "—", caption: "暂无播放与留存样本")
        chartView.curvePoints = []
        chartView.bars = []
        chartView.chartTitle = "内容表现与趋势"
        chartView.emptyNoticeText = "请先从左侧列表选择一条内容以查看复盘趋势图"

        metricsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "chart.bar", title: "未选中内容条目", subtitle: "选中一条视频后可导入平台 CSV 或录入过程复盘指标。", actionTitle: "导入发布数据 CSV…", target: self, action: #selector(importCSVTapped)), to: metricsStack)
        hypStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "flask", title: "未选中内容条目", subtitle: "选中一条内容后可记录与复盘实验假设。", actionTitle: "选择或新建条目", target: self, action: #selector(pickOrCreateItemTapped)), to: hypStack)
        commentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "bubble.left.and.bubble.right", title: "未选中内容条目", subtitle: "选中一条内容后可提炼评论区洞察。", actionTitle: "选择或新建条目", target: self, action: #selector(pickOrCreateItemTapped)), to: commentStack)
    }

    @objc func pickOrCreateItemTapped() {
        onPickOrCreateItem?()
    }

    @objc func focusHypInputTapped() {
        seg.selectedSegment = 1
        showTab()
        hypVarField.window?.makeFirstResponder(hypVarField)
    }

    @objc func focusCommentInputTapped() {
        seg.selectedSegment = 2
        showTab()
        commentInputView.window?.makeFirstResponder(commentInputView)
    }
}
