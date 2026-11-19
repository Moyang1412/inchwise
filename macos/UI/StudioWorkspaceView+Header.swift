import AppKit

/// 创作台 header: the title is the document's own heading (edit in place, ↩ goes to the body, esc reverts),
/// the four tabs sit at its right, and one quiet line says where this piece is going.
extension StudioWorkspaceView {
    static let headerHeight: CGFloat = 62
    static let tabSymbols = ["text.alignleft", "photo.on.rectangle", "film.stack", "clock.arrow.circlepath"]
    static let rhythmHiddenKey = "CutLoomStudioRhythmRailHidden"
    static let rhythmRailWidth: CGFloat = 248

    func buildHeader() {
        titleField.isBordered = false
        titleField.isBezeled = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.usesSingleLineMode = true
        titleField.cell?.isScrollable = true
        titleField.placeholderAttributedString = NSAttributedString(string: "给这条起个标题", attributes: [
            .font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor.tertiaryLabelColor,
        ])
        titleField.delegate = self
        titleField.identifier = NSUserInterfaceItemIdentifier("studio.title")
        titleField.setAccessibilityLabel("标题")
        titleField.toolTip = "点击改标题，回车写正文"
        titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for (index, symbol) in Self.tabSymbols.enumerated() {
            seg.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .regular)), forSegment: index)
            seg.setImageScaling(.scaleProportionallyDown, forSegment: index)
            seg.setToolTip(["脚本与节奏 ⌘1", "标题与封面 ⌘2", "分镜表 ⌘3", "版本对比 ⌘4"][index], forSegment: index)
        }
        seg.setContentCompressionResistancePriority(.required, for: .horizontal)

        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metaLabel.identifier = NSUserInterfaceItemIdentifier("studio.meta")

        let titleRow = NSStackView(views: [titleField, seg])
        titleRow.alignment = .centerY
        titleRow.spacing = ThemeTokens.Spacing.lg
        editorToolbar.orientation = .vertical
        editorToolbar.alignment = .leading
        editorToolbar.spacing = 2
        editorToolbar.edgeInsets = NSEdgeInsets(top: 10, left: 28, bottom: 0, right: 24)
        editorToolbar.addArrangedSubview(titleRow)
        editorToolbar.addArrangedSubview(metaLabel)
        titleRow.widthAnchor.constraint(equalTo: editorToolbar.widthAnchor, constant: -52).isActive = true
        metaLabel.widthAnchor.constraint(lessThanOrEqualTo: editorToolbar.widthAnchor, constant: -52).isActive = true
    }

    /// 「● 小红书 · 11月20日 20:00 发布 · 2 版脚本 · 3 个镜头」— only the parts that exist.
    func updateHeader(item: ContentItem, switched: Bool) {
        if switched || !PanelUI.isEditing(titleField) { titleField.stringValue = item.title }
        let text = NSMutableAttributedString()
        let caption: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
        var parts: [String] = []
        if let platform = item.platform, !platform.isEmpty {
            text.append(NSAttributedString(string: "● ", attributes: [
                .font: NSFont.systemFont(ofSize: 9), .foregroundColor: PanelUI.platformColor(platform), .baselineOffset: 1,
            ]))
            parts.append(PanelUI.displayPlatformName(platform))
        } else {
            parts.append("还没定平台")
        }
        if let scheduled = item.scheduledAt.flatMap(Self.scheduleText) { parts.append(scheduled + " 发布") }
        if cachedVersions.count > 1 { parts.append("\(cachedVersions.count) 版脚本") }
        if !item.storyboardShots.isEmpty { parts.append("\(item.storyboardShots.count) 个镜头") }
        if !item.packagingOptions.isEmpty { parts.append("\(item.packagingOptions.count) 套标题封面") }
        text.append(NSAttributedString(string: parts.joined(separator: " · "), attributes: caption))
        metaLabel.attributedStringValue = text
    }

    static func scheduleText(_ iso: String) -> String? {
        let parser = ISO8601DateFormatter()
        guard let date = parser.date(from: iso) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    func commitTitleEdit() {
        guard let id = lastLoadedItemID, var item = store.items.first(where: { $0.id == id }) else { return }
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { titleField.stringValue = item.title; return }
        guard title != item.title else { return }
        item.title = title
        if reportSave(store.update(item: item)) { onMutated?() }
    }

    @objc(control:textView:doCommandBySelector:)
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === titleField else { return false }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            titleField.stringValue = store.items.first(where: { $0.id == lastLoadedItemID })?.title ?? titleField.stringValue
            window?.makeFirstResponder(scriptTextView)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.insertTab(_:)) {
            commitTitleEdit()
            seg.selectedSegment = 0
            showActiveTab()
            window?.makeFirstResponder(scriptTextView)
            return true
        }
        return false
    }

    // MARK: 节奏 rail

    func wireRhythmRail() {
        rhythmRail.onSelectBeat = { [weak self] beat in self?.jump(to: beat) }
        rhythmRail.onSetTarget = { [weak self] button in self?.showDurationTargetMenu(button) }
        rhythmToggle.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
        rhythmToggle.imagePosition = .imageLeading
        rhythmToggle.font = ThemeTokens.Typography.caption
        rhythmToggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        rhythmToggle.identifier = NSUserInterfaceItemIdentifier("studio.rhythm.toggle")
    }

    func jump(to beat: ScriptBeat) {
        window?.makeFirstResponder(scriptTextView)
        scriptTextView.setSelectedRange(NSRange(location: beat.range.location, length: 0))
        scriptTextView.scrollRangeToVisible(beat.range)
        if window != nil, beat.range.length > 0 { scriptTextView.showFindIndicator(for: beat.range) }
    }

    @objc func toggleRhythmRailTapped() {
        let hidden = !UserDefaults.standard.bool(forKey: Self.rhythmHiddenKey)
        UserDefaults.standard.set(hidden, forKey: Self.rhythmHiddenKey)
        updateRhythmRailVisibility()
    }

    /// Shown on 脚本 unless the user hid it, the page is in 专注写作, or the paper is too narrow for a 560 pt column.
    func updateRhythmRailVisibility() {
        let userHidden = UserDefaults.standard.bool(forKey: Self.rhythmHiddenKey)
        let roomy = bounds.width == 0 || bounds.width - 8 >= 560 + Self.rhythmRailWidth   // tabContainer insets 4 + 4
        let show = !userHidden && !isWritingFocused && roomy
        rhythmToggle.isHidden = isWritingFocused || !roomy || seg.selectedSegment != 0
        rhythmToggle.title = show ? "收起节奏" : "节奏"
        rhythmToggle.contentTintColor = .tertiaryLabelColor
        rhythmToggle.setAccessibilityLabel(show ? "收起节奏栏" : "显示节奏栏")
        let guideInset = show && seg.selectedSegment == 0 ? -(Self.rhythmRailWidth + 4) : 0
        if statusGuideTrailing.constant != guideInset { statusGuideTrailing.constant = guideInset }
        guard rhythmRail.isHidden == show else { return }
        rhythmRail.isHidden = !show
        rhythmRailWidthConstraint.constant = show ? Self.rhythmRailWidth : 0
    }

    func refreshRhythmRail() {
        rhythmRail.update(text: scriptTextView.string, wordsPerMinute: wpmSlider.integerValue, targetSeconds: durationTargetSeconds)
        rhythmRail.highlight(caret: editorCaret)
    }

    /// The caret only counts while the script editor has focus.
    var editorCaret: Int? { window?.firstResponder === scriptTextView ? scriptTextView.selectedRange().location : nil }

    @objc func textViewDidChangeSelection(_ notification: Notification) {
        guard (notification.object as? NSTextView) === scriptTextView, !rhythmRail.isHidden else { return }
        rhythmRail.highlight(caret: editorCaret)
    }
}
