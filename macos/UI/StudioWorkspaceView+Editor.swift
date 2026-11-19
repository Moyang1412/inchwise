import AppKit

extension StudioWorkspaceView {
    func buildScriptTab() {
        scriptTextView.delegate = self
        scriptTextView.showsTimeMarks = showsTimeMarks
        scriptTextView.onCompositionEnd = { [weak self] in self?.scheduleScriptTimingRefresh() }
        scriptScroll.drawsBackground = false
        applyScriptTypography()

        mythField.placeholderString = "观众现在是怎么想的，一句话"
        hookField.placeholderString = "开口第一句，要让人停下来"
        summaryFields.orientation = .horizontal
        summaryFields.alignment = .top
        summaryFields.distribution = .fillEqually
        summaryFields.spacing = ThemeTokens.Spacing.lg
        summaryFields.addArrangedSubview(summaryField("他们以为", input: mythField))
        summaryFields.addArrangedSubview(summaryField("前 5 秒要说", input: hookField))
        summaryToggle.title = "这条要说清什么"
        summaryToggle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        summaryToggle.contentTintColor = .secondaryLabelColor
        summaryToggle.imagePosition = .imageTrailing
        updateSummaryVisibility()

        // The brief: a soft card above the page, so the two answers read as framing, not as body text.
        let briefCard = ThemedLayerView()
        briefCard.cornerRadiusValue = ThemeTokens.Radius.lg
        briefCard.dynamicBackgroundProvider = { ThemeTokens.cardSurface }
        briefCard.identifier = NSUserInterfaceItemIdentifier("studio.brief")
        let briefStack = NSStackView(views: [summaryToggle, summaryFields])
        briefStack.orientation = .vertical
        briefStack.alignment = .leading
        briefStack.spacing = 8
        briefStack.detachesHiddenViews = true
        summaryFields.widthAnchor.constraint(equalTo: briefStack.widthAnchor).isActive = true
        PanelUI.pin(briefStack, inside: briefCard, insets: NSEdgeInsets(top: 9, left: 14, bottom: 11, right: 14))

        qaBanner.isHidden = true
        qaBannerLabel.maximumNumberOfLines = 6
        qaBannerLabel.lineBreakMode = .byWordWrapping
        let dismiss = PanelUI.makeInlineButton("收起", target: self, action: #selector(dismissQABannerTapped))
        let qaRow = NSStackView(views: [qaBannerLabel, NSView(), dismiss])
        qaRow.alignment = .centerY
        qaRow.spacing = 8
        PanelUI.pinFill(qaRow, inside: qaBanner)

        PanelUI.pinFill(scriptScroll, inside: scriptEditorHost)
        scriptEmptyOverlay.translatesAutoresizingMaskIntoConstraints = false
        scriptEditorHost.addSubview(scriptEmptyOverlay)
        NSLayoutConstraint.activate([
            scriptEmptyOverlay.centerXAnchor.constraint(equalTo: scriptEditorHost.centerXAnchor),
            scriptEmptyOverlay.centerYAnchor.constraint(equalTo: scriptEditorHost.centerYAnchor),
            scriptEmptyOverlay.leadingAnchor.constraint(greaterThanOrEqualTo: scriptEditorHost.leadingAnchor),
            scriptEmptyOverlay.trailingAnchor.constraint(lessThanOrEqualTo: scriptEditorHost.trailingAnchor),
        ])

        let header = NSStackView(views: [briefCard, qaBanner])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 8
        header.detachesHiddenViews = true
        [briefCard, qaBanner].forEach {
            $0.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        }
        header.translatesAutoresizingMaskIntoConstraints = false
        scriptHeader.addSubview(header)
        NSLayoutConstraint.activate(centeredEditorWidth(header, in: scriptHeader) + [
            header.topAnchor.constraint(equalTo: scriptHeader.topAnchor),
            header.bottomAnchor.constraint(equalTo: scriptHeader.bottomAnchor),
        ])

        let contents = NSStackView(views: [scriptHeader, scriptEditorHost])
        contents.orientation = .vertical
        contents.alignment = .leading
        contents.spacing = 8
        contents.detachesHiddenViews = true
        [scriptHeader, scriptEditorHost].forEach {
            $0.widthAnchor.constraint(equalTo: contents.widthAnchor).isActive = true
        }
        contents.translatesAutoresizingMaskIntoConstraints = false
        let paper = ThemedLayerView()
        paper.dynamicBackgroundProvider = { .textBackgroundColor }
        PanelUI.pinFill(paper, inside: scriptTab)
        let editorPane = NSView()
        editorPane.translatesAutoresizingMaskIntoConstraints = false
        rhythmRail.translatesAutoresizingMaskIntoConstraints = false
        paper.addSubview(editorPane)
        paper.addSubview(rhythmRail)
        editorPane.addSubview(contents)
        let gutter = StudioScriptTextView.timeMarkInset
        NSLayoutConstraint.activate(centeredEditorWidth(contents, in: editorPane, margin: 0, maxWidth: 680 + gutter * 2) + [
            editorPane.topAnchor.constraint(equalTo: paper.topAnchor),
            editorPane.bottomAnchor.constraint(equalTo: paper.bottomAnchor),
            editorPane.leadingAnchor.constraint(equalTo: paper.leadingAnchor),
            editorPane.trailingAnchor.constraint(equalTo: rhythmRail.leadingAnchor),
            rhythmRail.topAnchor.constraint(equalTo: paper.topAnchor),
            rhythmRail.bottomAnchor.constraint(equalTo: paper.bottomAnchor),
            rhythmRail.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            rhythmRailWidthConstraint,
            contents.topAnchor.constraint(equalTo: editorPane.topAnchor, constant: 12),
            contents.bottomAnchor.constraint(equalTo: editorPane.bottomAnchor),
        ])
    }

    private func summaryField(_ title: String, input: NSTextField) -> NSView {
        let label = PanelUI.makeInlineCaption(title, size: 11)
        label.textColor = .tertiaryLabelColor
        input.isBordered = false
        input.isBezeled = false
        input.drawsBackground = false
        input.font = ThemeTokens.Typography.body
        if let placeholder = input.placeholderString {
            input.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
                .font: ThemeTokens.Typography.body,
                .foregroundColor: NSColor.tertiaryLabelColor,
            ])
        }
        input.focusRingType = .none
        input.lineBreakMode = .byTruncatingTail
        input.cell?.isScrollable = true
        input.delegate = self
        input.setAccessibilityLabel(title)
        input.setContentHuggingPriority(.defaultLow, for: .horizontal)
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cell = NSStackView(views: [label, input])
        cell.orientation = .vertical
        cell.alignment = .leading
        cell.spacing = 2
        input.widthAnchor.constraint(equalTo: cell.widthAnchor).isActive = true
        return cell
    }

    @objc func toggleSummary() {
        let collapsed = !summaryFields.isHidden
        if collapsed, PanelUI.isEditing(mythField) || PanelUI.isEditing(hookField) {
            window?.makeFirstResponder(summaryToggle)
        }
        UserDefaults.standard.set(collapsed, forKey: Self.summaryCollapsedKey)
        updateSummaryVisibility()
    }

    private func updateSummaryVisibility(override: Bool? = nil) {
        let collapsed = override ?? UserDefaults.standard.bool(forKey: Self.summaryCollapsedKey)
        summaryFields.isHidden = collapsed
        summaryToggle.image = NSImage(systemSymbolName: collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .regular))
        summaryToggle.toolTip = collapsed ? "展开提要" : "折叠提要"
        summaryToggle.setAccessibilityLabel(summaryToggle.toolTip)
    }

    func focusPipelineHook() {
        seg.selectedSegment = 0
        showActiveTab()
        if summaryFields.isHidden { updateSummaryVisibility(override: false) }
        window?.makeFirstResponder(hookField)
    }

    func buildStatusBar() {
        pacingLabel.font = ThemeTokens.Typography.mono
        pacingLabel.textColor = .tertiaryLabelColor
        pacingLabel.lineBreakMode = .byTruncatingTail
        pacingLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        paceButton.toolTip = "调整阅读语速"
        paceButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        qaBadge.onActivate = { [weak self] in
            guard let self else { return }
            if self.qaBanner.isHidden { self.runCreatorLintTapped() } else { self.dismissQABannerTapped() }
        }
        durationTargetButton.toolTip = "设定这条内容的目标时长"
        durationTargetButton.font = ThemeTokens.Typography.mono
        durationTargetButton.contentTintColor = .tertiaryLabelColor
        durationTargetButton.imagePosition = .imageLeading
        durationTargetButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        [pacingLabel, paceButton, durationTargetButton, qaBadge].forEach { pacingControls.addArrangedSubview($0) }
        pacingControls.spacing = 8
        pacingControls.setCustomSpacing(2, after: pacingLabel) // keep "约 2 秒 · 240 字/分" evenly spaced
        pacingControls.alignment = .centerY

        statusSpinner.style = .spinning
        statusSpinner.controlSize = .small
        statusSpinner.isDisplayedWhenStopped = false
        let activityLabel = PanelUI.makeCaption("正在生成…", size: 11)
        activityLabel.lineBreakMode = .byTruncatingTail
        activityLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        [statusSpinner, activityLabel, cancelGenerationButton].forEach { generationStatus.addArrangedSubview($0) }
        generationStatus.alignment = .centerY
        generationStatus.spacing = 4
        generationStatus.isHidden = true

        statusHintLabel.font = ThemeTokens.Typography.caption
        statusHintLabel.lineBreakMode = .byTruncatingTail
        statusHintLabel.maximumNumberOfLines = 1
        statusHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        [pacingControls, spacer, generationStatus, statusHintLabel, statusDetailsButton, rhythmToggle].forEach { statusBar.addArrangedSubview($0) }
        statusBar.setCustomSpacing(ThemeTokens.Spacing.lg, after: statusDetailsButton)
        statusBar.alignment = .centerY
        statusBar.spacing = 8
        statusBar.detachesHiddenViews = true
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusBar)
        // The bar follows the writing column: when the 节奏 rail is open the guide's trailing edge moves in.
        addLayoutGuide(statusGuide)
        let fill = statusBar.widthAnchor.constraint(equalTo: statusGuide.widthAnchor, constant: -64)
        fill.priority = .init(480)
        NSLayoutConstraint.activate([
            statusGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            statusGuideTrailing,
            statusBar.centerXAnchor.constraint(equalTo: statusGuide.centerXAnchor),
            statusBar.widthAnchor.constraint(lessThanOrEqualToConstant: 680),
            statusBar.leadingAnchor.constraint(greaterThanOrEqualTo: statusGuide.leadingAnchor, constant: 32),
            fill,
            statusBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 28),
        ])
        syncSaveStatus("已保存", color: .tertiaryLabelColor)
    }

    private func centeredEditorWidth(_ content: NSView, in holder: NSView, margin: CGFloat = 32, maxWidth: CGFloat = 680) -> [NSLayoutConstraint] {
        let useAvailableWidth = content.widthAnchor.constraint(equalTo: holder.widthAnchor, constant: -2 * margin)
        useAvailableWidth.priority = .init(480)
        return [
            content.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor, constant: margin),
            useAvailableWidth,
        ]
    }

    var showsTimeMarks: Bool {
        UserDefaults.standard.object(forKey: Self.timeMarksDefaultsKey) as? Bool ?? true
    }

    func toggleTimeMarks() {
        let show = !showsTimeMarks
        UserDefaults.standard.set(show, forKey: Self.timeMarksDefaultsKey)
        scriptTextView.showsTimeMarks = show
    }

    func scheduleScriptTimingRefresh() {
        scriptTimingTimer?.cancel()
        scriptTimingTimer = PanelUI.feedbackTimer(after: .milliseconds(100)) { [weak self] in
            self?.updatePacingReadout()
        }
    }

    func updatePacingReadout() {
        scriptTimingTimer?.cancel()
        scriptTimingTimer = nil
        let wpm = wpmSlider.integerValue
        scriptTextView.durationTarget = durationTargetSeconds
        guard let timing = scriptTextView.refreshTiming(wordsPerMinute: wpm) else { return }
        refreshRhythmRail()
        let chars = timing.characterCount
        let rate = Double(max(wpm, 1)) / 60
        let seconds = Int(ceil(Double(chars) / rate))
        let time = seconds < 60 ? "\(seconds) 秒" : "\(seconds / 60) 分 \(seconds % 60) 秒"
        pacingLabel.stringValue = "\(chars) 字 · 约 \(time) ·"
        paceButton.title = "\(wpm) 字/分"
        paceButton.font = ThemeTokens.Typography.mono
        paceButton.contentTintColor = .tertiaryLabelColor
        paceNote.stringValue = "\(wpm) 字/分 · 前 5 秒约 \(Int(rate * 5)) 字"
        wpmSlider.setAccessibilityValue("\(wpm) 字/分")
        updateDurationTarget(estimatedSeconds: seconds)
    }

    // MARK: Duration target (per item, UserDefaults only — not part of state.json)

    static func durationTargetKey(_ itemID: String) -> String { "CutLoom.durationTarget.\(itemID)" }
    static let durationTargetChoices = [30, 60, 90, 120, 180]

    var durationTargetSeconds: Int? {
        guard let id = store.selectedItem?.id else { return nil }
        let value = UserDefaults.standard.integer(forKey: Self.durationTargetKey(id))
        return value > 0 ? value : nil
    }

    static func clock(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }

    func updateDurationTarget(estimatedSeconds: Int) {
        guard let target = durationTargetSeconds else {
            durationTargetButton.title = "时长目标"
            durationTargetButton.image = nil
            durationTargetButton.contentTintColor = .tertiaryLabelColor
            durationTargetButton.setAccessibilityValue("未设定")
            return
        }
        let progress = Double(estimatedSeconds) / Double(target)
        let over = estimatedSeconds > target
        durationTargetButton.image = Self.progressRing(progress: progress, over: over)
        durationTargetButton.title = "\(Self.clock(estimatedSeconds)) / \(Self.clock(target))"
        durationTargetButton.contentTintColor = over ? .systemOrange : .secondaryLabelColor
        durationTargetButton.setAccessibilityValue(over ? "超出目标 \(estimatedSeconds - target) 秒" : "已到目标的 \(Int(min(progress, 1) * 100))%")
    }

    /// 12 pt ring: track in quaternary, progress in the accent colour (orange once over target).
    static func progressRing(progress: Double, over: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let ring = rect.insetBy(dx: 1.5, dy: 1.5)
            let track = NSBezierPath(ovalIn: ring)
            track.lineWidth = 2
            NSColor.quaternaryLabelColor.setStroke()
            track.stroke()
            let fraction = max(0, min(1, progress))
            guard fraction > 0 else { return true }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: rect.midX, y: rect.midY), radius: ring.width / 2,
                          startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
            arc.lineWidth = 2
            arc.lineCapStyle = .round
            (over ? NSColor.systemOrange : NSColor.controlAccentColor).setStroke()
            arc.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    @objc func showDurationTargetMenu(_ sender: NSButton) {
        let menu = NSMenu(title: "时长目标")
        let current = durationTargetSeconds
        let none = menu.addItem(withTitle: "不设目标", action: #selector(setDurationTarget(_:)), keyEquivalent: "")
        none.tag = 0
        none.target = self
        none.state = current == nil ? .on : .off
        menu.addItem(.separator())
        for seconds in Self.durationTargetChoices {
            let title = seconds < 60 ? "\(seconds) 秒" : (seconds % 60 == 0 ? "\(seconds / 60) 分钟" : "\(seconds / 60) 分 \(seconds % 60) 秒")
            let item = menu.addItem(withTitle: title, action: #selector(setDurationTarget(_:)), keyEquivalent: "")
            item.tag = seconds
            item.target = self
            item.state = current == seconds ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    @objc func setDurationTarget(_ sender: NSMenuItem) {
        guard let id = store.selectedItem?.id else { return }
        let key = Self.durationTargetKey(id)
        if sender.tag > 0 { UserDefaults.standard.set(sender.tag, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        updatePacingReadout()
    }

    /// 专注写作 turns on paragraph dimming and (unless switched off in 「显示」) typewriter scrolling.
    func applyWritingAids() {
        scriptTextView.dimsInactiveParagraphs = isWritingFocused
        scriptTextView.typewriterScrolling = isWritingFocused && StudioScriptTextView.typewriterPreferred
    }

    @objc func showPacePopover(_ sender: NSButton) {
        if pacePopover.isShown { pacePopover.close(); return }
        if pacePopover.contentViewController == nil {
            wpmSlider.target = self
            wpmSlider.action = #selector(wpmChanged)
            wpmSlider.isContinuous = true
            wpmSlider.setAccessibilityLabel("语速")
            let content = NSStackView(views: [PanelUI.makeSectionTitle("语速"), wpmSlider, paceNote])
            content.orientation = .vertical
            content.alignment = .leading
            content.spacing = 8
            wpmSlider.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 100))
            PanelUI.pin(content, inside: controller.view)
            pacePopover.contentViewController = controller
            pacePopover.contentSize = NSSize(width: 240, height: 100)
            pacePopover.behavior = .transient
        }
        pacePopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    func syncSaveStatus(_ message: String? = nil, color: NSColor? = nil) {
        if let message, message != statusHintLabel.stringValue {
            statusHintLabel.stringValue = message
            // A fresh 「已保存」 eases in, so the save is noticed without a flash.
            let fade = Motion.duration(Motion.reveal)
            if fade > 0, message == "已保存", window != nil {
                statusHintLabel.alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = fade
                    self.statusHintLabel.animator().alphaValue = 1
                }
            } else {
                statusHintLabel.alphaValue = 1
            }
        }
        if let color { statusHintLabel.textColor = color }
        let tint = statusHintLabel.textColor
        let isFailure = tint == .systemRed
        let showsDetails = isFailure || tint == .systemOrange
        if !showsDetails { saveDetailsPopover.close() }
        statusHintLabel.isHidden = showsDetails
        statusDetailsButton.isHidden = !showsDetails
        statusDetailsButton.title = isFailure ? "未保存" : "已保存 · 有警告"
        statusDetailsButton.contentTintColor = tint
        statusDetailsButton.toolTip = showsDetails ? statusHintLabel.stringValue : nil
    }

    @objc func showSaveDetails(_ sender: NSButton) {
        if saveDetailsPopover.isShown { saveDetailsPopover.close(); return }
        let label = NSTextField(wrappingLabelWithString: statusHintLabel.stringValue)
        label.font = ThemeTokens.Typography.secondary
        let controller = NSViewController()
        controller.view = NSView()
        label.widthAnchor.constraint(equalToConstant: 260).isActive = true
        PanelUI.pin(label, inside: controller.view)
        saveDetailsPopover.contentViewController = controller
        saveDetailsPopover.contentSize = controller.view.fittingSize
        saveDetailsPopover.behavior = .transient
        saveDetailsPopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    func applyScriptTypography() {
        let font = NSFont.systemFont(ofSize: scriptFontSize)
        let paragraph = PanelUI.makeBodyParagraphStyle(lineSpacing: 0, paragraphSpacing: 4) // scripts usually separate paragraphs with blank lines already
        paragraph.minimumLineHeight = scriptFontSize * 1.6
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph,
        ]
        scriptTextView.font = font
        scriptTextView.defaultParagraphStyle = paragraph
        scriptTextView.typingAttributes = attributes
        if let storage = scriptTextView.textStorage, storage.length > 0 {
            storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    @objc func decreaseFontTapped() { setScriptFontSize(max(13, scriptFontSize - 1)) }
    @objc func increaseFontTapped() { setScriptFontSize(min(20, scriptFontSize + 1)) }
    @objc func resetFontTapped() { setScriptFontSize(15) }

    private func setScriptFontSize(_ size: CGFloat) {
        scriptFontSize = size
        UserDefaults.standard.set(Double(size), forKey: Self.scriptFontDefaultsKey)
        applyScriptTypography()
    }
}
