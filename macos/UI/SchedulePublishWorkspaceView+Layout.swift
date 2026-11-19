import AppKit

/// 排期 layout: the calendar is the page (full height, left); everything about the selected item — when, what each
/// platform shows, whether the package is complete — lives in one inspector column on the right.
extension SchedulePublishWorkspaceView {
    static let inspectorWidth: CGFloat = 340

    func assembleCalendarAndInspector(calendarSection: NSView, variantSection: NSView, specSection: NSView, clearButton: NSButton) {
        inspectorTitle.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        inspectorTitle.lineBreakMode = .byTruncatingTail
        inspectorTitle.maximumNumberOfLines = 2
        inspectorTitle.cell?.wraps = true
        inspectorTitle.preferredMaxLayoutWidth = 240
        inspectorTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        inspectorMeta.textColor = .secondaryLabelColor
        inspectorMeta.lineBreakMode = .byTruncatingTail
        inspectorMeta.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [inspectorTitle, inspectorMeta])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 3

        // 发布时间: pick a day on the calendar, the time here, then one button.
        let timeTitle = PanelUI.makeSectionTitle("发布时间", size: 12)
        timeTitle.textColor = .secondaryLabelColor
        let hint = PanelUI.makeInlineCaption("在日历上点一天，或把左侧条目拖上去", size: 11)
        hint.textColor = .tertiaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let timeRow = NSStackView(views: [scheduleTimePicker, schedBtn, NSView()])
        timeRow.alignment = .centerY
        timeRow.spacing = ThemeTokens.Spacing.sm
        schedBtn.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        // 取消排期 sits with the hint so the time row stays narrow enough for a compact window.
        let hintRow = NSStackView(views: [hint, NSView(), clearButton])
        hintRow.alignment = .centerY
        hintRow.spacing = ThemeTokens.Spacing.sm
        let timeCard = PanelUI.makeCard(radius: ThemeTokens.Radius.lg)
        let timeStack = NSStackView(views: [timeTitle, timeRow, hintRow])
        timeStack.orientation = .vertical
        timeStack.alignment = .leading
        timeStack.spacing = 6
        timeRow.widthAnchor.constraint(equalTo: timeStack.widthAnchor).isActive = true
        hintRow.widthAnchor.constraint(equalTo: timeStack.widthAnchor).isActive = true
        PanelUI.pin(timeStack, inside: timeCard, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))

        variantSection.translatesAutoresizingMaskIntoConstraints = false
        specSection.translatesAutoresizingMaskIntoConstraints = false
        variantSection.heightAnchor.constraint(equalToConstant: 360).isActive = true
        specSection.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true

        let itemArea = NSStackView(views: [timeCard, variantSection, specSection])
        itemArea.orientation = .vertical
        itemArea.alignment = .width
        itemArea.spacing = ThemeTokens.Spacing.sm
        [timeCard, variantSection, specSection].forEach { $0.widthAnchor.constraint(equalTo: itemArea.widthAnchor).isActive = true }
        selectedItemArea = itemArea

        let empty = PanelUI.makeEmptyState(symbol: "calendar.badge.clock", brand: .schedule, title: "选一条内容来排期",
                                           subtitle: "选中后在这里定时间、改各平台文案、检查发布包。",
                                           actionTitle: "选择或新建条目", target: self, action: #selector(pickOrCreateItemTapped))
        emptyItemHint = empty

        let (inspectorScroll, inspectorStack) = PanelUI.makeScrollStack(spacing: 12, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
        inspectorScroll.identifier = NSUserInterfaceItemIdentifier("schedule.inspector")
        PanelUI.addFullWidthRow(header, to: inspectorStack)
        PanelUI.addFullWidthRow(itemArea, to: inspectorStack)
        PanelUI.addFullWidthRow(empty, to: inspectorStack)

        let hairline = ThemedLayerView()
        hairline.dynamicBackgroundProvider = { ThemeTokens.hairlineBorder }
        [calendarSection, inspectorScroll, hairline].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        let preferred = inspectorScroll.widthAnchor.constraint(equalToConstant: Self.inspectorWidth)
        // Below the window's stay-put priority: compact windows give the calendar room before the inspector grows.
        preferred.priority = NSLayoutConstraint.Priority(450)
        NSLayoutConstraint.activate([
            calendarSection.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            calendarSection.leadingAnchor.constraint(equalTo: leadingAnchor),
            calendarSection.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            calendarSection.trailingAnchor.constraint(equalTo: hairline.leadingAnchor, constant: -4),
            hairline.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            hairline.widthAnchor.constraint(equalToConstant: 0.5),
            hairline.trailingAnchor.constraint(equalTo: inspectorScroll.leadingAnchor),
            inspectorScroll.topAnchor.constraint(equalTo: topAnchor),
            inspectorScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            inspectorScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            preferred,
            inspectorScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 252),
        ])
        // A soft cap: required, it would turn the inspector's minimum into a page minimum of min / 0.45.
        let cap = inspectorScroll.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.45)
        cap.priority = NSLayoutConstraint.Priority(480)
        cap.isActive = true
    }

    /// 「已排 11月19日 16:26 · 小红书」or 「还没排期」.
    func updateInspectorHeader(_ item: ContentItem?) {
        guard let item else {
            inspectorTitle.stringValue = ""
            inspectorMeta.stringValue = ""
            inspectorTitle.isHidden = true
            inspectorMeta.isHidden = true
            return
        }
        inspectorTitle.isHidden = false
        inspectorMeta.isHidden = false
        inspectorTitle.stringValue = item.title
        let platform = item.platform.map(PanelUI.displayPlatformName)
        if let when = item.scheduledAt.flatMap(StudioWorkspaceView.scheduleText) {
            inspectorMeta.stringValue = "已排 \(when)" + (platform.map { " · \($0)" } ?? "")
            inspectorMeta.textColor = .secondaryLabelColor
        } else {
            inspectorMeta.stringValue = "还没排期" + (platform.map { " · 计划发 \($0)" } ?? "")
            inspectorMeta.textColor = .systemOrange
        }
    }
}
