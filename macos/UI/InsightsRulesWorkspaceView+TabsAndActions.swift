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
            styleSaveFeedback,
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

    @discardableResult
    func commitPendingEdits() -> Bool {
        if styleDirty {
            let anyStyleText = [styleNameField, styleToneField, styleOpenField, styleAvoidField]
                .contains { !$0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if anyStyleText {
                guard persistStyleFields() else { return false }
            }
            styleDirty = false
        }

        if let targetID = loadedItemID {
            let values = metricFields.map(\.stringValue)
            if values.contains(where: { !$0.isEmpty }) {
                metricDrafts[targetID] = (metricPlatform.titleOfSelectedItem ?? "B站", values, metricObservedAt.dateValue)
            } else {
                metricDrafts.removeValue(forKey: targetID)
            }
        }
        return true
    }

    private func persistStyleFields() -> Bool {
        let saved = store.saveStyleCard(name: styleNameField.stringValue, summary: "口播深度创作卡", tone: styleToneField.stringValue, opening: styleOpenField.stringValue, avoidCSV: styleAvoidField.stringValue)
        EditDrafts.showResult(saved, store: store, on: styleSaveFeedback)
        styleDirty = !saved
        return saved
    }

    @discardableResult
    private func collectAndRecordMetric(for targetID: String) -> Bool {
        let plat = metricPlatform.titleOfSelectedItem ?? "B站"
        let dropSec = VideoDataIngestEngine.parsePercentOrNumber(dropSecField.stringValue).flatMap { Int(exactly: $0.rounded()) }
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
            store.errorMessage = "请至少填写一项有效的复盘指标（支持带 % 或秒数）后再记录"
            return false
        }
        let result = store.recordVideoMetric(itemID: targetID, platform: plat, intValues: ints, doubleValues: doubles, variantID: nil, retentionNotes: notes, observedAt: metricObservedAt.dateValue)
        guard result == "已记录指标快照" else {
            store.errorMessage = result
            return false
        }
        store.errorMessage = nil
        metricDrafts.removeValue(forKey: targetID)
        metricFields.forEach { $0.stringValue = "" }
        return true
    }

    @objc func tabChanged() {
        commitPendingEdits()
        showTab()
        reload()
    }

    @objc func recordVideoMetricTapped() {
        guard let selected = store.selectedID, selected == loadedItemID else { return }
        _ = collectAndRecordMetric(for: selected)
        onMutated?()
        reload()
    }

    @objc func importCSVTapped() {
        let panel = NSOpenPanel()
        panel.title = "选择平台导出的作品数据（CSV / TSV / JSON）"
        panel.canChooseFiles = true
        panel.allowedContentTypes = []
        let templateButton = PanelUI.makeActionButton("导出作品数据模板…", target: self, action: #selector(exportTemplateTapped))
        templateButton.sizeToFit()
        panel.accessoryView = templateButton
        panel.isAccessoryViewDisclosed = true
        if panel.runModal() == .OK, let url = panel.url {
            previewVideoImport(at: url)
        }
    }

    func previewVideoImport(at url: URL) {
        do {
            let records = try VideoDataIngestEngine.parseFile(at: url)
            let items = store.rawState["items"] as? [[String: Any]] ?? []
            let indices = records.map { record in
                let hint = record.match
                let noIdentifier = [hint.episodeId, hint.externalId, hint.platformPostId, hint.url, hint.issueCode, hint.title].allSatisfy {
                    $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
                }
                if noIdentifier, let item = store.selectedItem, window != nil, !isHiddenOrHasHiddenAncestor {
                    return items.firstIndex { $0["id"] as? String == item.id }
                }
                return store.resolveEpisodeIndex(match: hint, in: items, defaultItemID: nil, requireUnique: true)
            }
            let targets = indices.map { index in index.flatMap { items[$0]["id"] as? String } }
            let lines = records.enumerated().map { offset, record in
                let hint = [record.match.title, record.match.issueCode, record.match.platformPostId, record.match.episodeId, record.match.externalId, record.match.url].compactMap { $0 }.first
                guard targets[offset] != nil, let index = indices[offset] else { return "第 \(offset + 1) 条 · 跳过：\(hint ?? "无作品标识")（无法唯一匹配）" }
                let entry = items[index]
                let platform = record.binding?.platform ?? record.match.platform ?? entry["platform"] as? String ?? "通用"
                let scope = [record.binding != nil ? "发布绑定" : nil, record.coverPath != nil || record.coverUrl != nil ? "封面" : nil,
                             record.comments.isEmpty ? nil : "评论", record.hypothesisOutcomes.isEmpty ? nil : "假设结论"].compactMap { $0 }
                let dates = Array(Set(record.metrics.map { $0.observedAt ?? "未填采样时间，按导入时间记录" })).sorted().joined(separator: "、")
                let extras = (["\(record.metrics.count) 条指标"] + scope).joined(separator: "、")
                let basis = hint == nil ? "（无作品标识，确认后写入当前作品）" : ""
                return "第 \(offset + 1) 条 → \(entry["title"] as? String ?? "未命名") [\(platform)]\(basis) · \(extras)\(dates.isEmpty ? "" : " · \(dates)")"
            }
            let matched = targets.compactMap { $0 }.count
            let alert = NSAlert()
            alert.messageText = "预览作品数据导入"
            alert.informativeText = "\(url.lastPathComponent) · 匹配 \(matched) 条 / 跳过 \(records.count - matched) 条。只写入下方列出的目标；未匹配项不会写入当前作品。指标按现有规则去重。"
            let (scroll, text) = PanelUI.makeTextView(editable: false, font: .systemFont(ofSize: 12))
            scroll.frame = NSRect(x: 0, y: 0, width: 500, height: 200)
            text.string = lines.isEmpty ? "文件没有可导入记录。" : lines.joined(separator: "\n")
            alert.accessoryView = scroll
            if matched > 0 { alert.addButton(withTitle: "确认写入") }
            alert.addButton(withTitle: matched > 0 ? "取消" : "关闭")
            guard alert.runModal() == .alertFirstButtonReturn, matched > 0 else { return }
            let report = store.applyVideoDataRecords(records, sourceName: url.lastPathComponent, previewTargets: targets)
            if report.errors.isEmpty {
                store.errorMessage = nil
                store.statusMessage = report.summaryText
            } else {
                store.errorMessage = report.errors.joined(separator: "\n")
            }
            onMutated?()
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "无法预览作品数据"
            alert.runModal()
        }
    }

    @objc func exportTemplateTapped() {
        let jsonText = store.exportIngestTemplateJSON(itemID: store.selectedID)
        let panel = NSSavePanel()
        panel.title = "导出复盘数据导入模板"
        panel.nameFieldStringValue = "video-data-template.json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try jsonText.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = "无法导出模板"
                alert.runModal()
            }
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
        guard persistStyleFields() else { return }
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
        manualMetricForm.isHidden = true
        PanelUI.setItemControls(itemControls + [conclusionButton], hasSelection: false)
        commentInputView.isEditable = false

        kpiViews.update(value: "—", caption: "未选中内容条目")
        kpiEngage.update(value: "—", caption: "选择一条内容后汇总赞/藏/评/转")
        kpiRate.update(value: "—", caption: "暂无播放与留存样本")
        chartView.curvePoints = []
        chartView.bars = []
        chartView.chartTitle = "内容表现与趋势"
        chartView.emptyNoticeText = "请先从左侧列表选择一条内容以查看复盘趋势图"

        metricsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PanelUI.addFullWidthRow(PanelUI.makeCaption("请从内容列表选择一条作品；批量导入可用上方「录入数据」。"), to: metricsStack)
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
