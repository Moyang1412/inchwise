import AVFoundation
import AVKit
import AppKit

// MARK: - Shared UI & Domain Presentation Helpers

enum PanelUI {
    static func isEditing(_ field: NSTextField) -> Bool {
        guard let win = field.window, let editor = field.currentEditor() else { return false }
        return win.firstResponder === editor
    }

    static func isEditing(_ textView: NSTextView) -> Bool {
        guard let win = textView.window else { return false }
        return win.firstResponder === textView
    }

    static func statusPresentation(_ status: String) -> (label: String, color: NSColor) {
        switch status {
        case "idea": return ("灵感", .systemPurple)
        case "draft": return ("草稿", .systemBlue)
        case "review": return ("待审", .systemOrange)
        case "ready": return ("就绪", .systemGreen)
        case "scheduled": return ("已排期", .systemBlue)
        case "published": return ("已发布", .systemGreen)
        case "staged": return ("已预备", .systemGreen)
        case "planned": return ("已计划", .systemBlue)
        default: return (status, .systemGray)
        }
    }

    static func displayPlatformName(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return "未定平台"
        }
        switch trimmed.lowercased() {
        case "bilibili", "b站": return "B站"
        case "youtube", "yt": return "YouTube"
        case "douyin", "抖音": return "抖音"
        case "xiaohongshu", "xhs", "小红书": return "小红书"
        case "wechat", "gzh", "公众号": return "公众号"
        case "shipinhao", "channels", "视频号": return "视频号"
        case "kuaishou", "快手": return "快手"
        case "tiktok": return "TikTok"
        case "x", "twitter": return "X"
        case "instagram", "ig": return "Instagram"
        default: return trimmed
        }
    }

    static func displayDataSource(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return "未知来源"
        }
        if trimmed == "manual" { return "手动录入" }
        if trimmed.hasPrefix("csv:") { return "CSV 导入" }
        if trimmed.hasPrefix("agent:") { return "AI 投递" }
        if trimmed.hasPrefix("browser:") { return "浏览器助手" }
        return trimmed
    }

    /// YouTube's own red, #FF0000, in both modes.
    private static let youtubeRed = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    /// 小红书: a shade lighter than YouTube's red (#FF4D5E), so the two reds still tell apart side by side.
    private static let xiaohongshuRed = ThemeTokens.dynamic(
        "platform.xiaohongshu",
        light: { NSColor(srgbRed: 1.00, green: 0.302, blue: 0.369, alpha: 1) },
        dark: { NSColor(srgbRed: 1.00, green: 0.40, blue: 0.46, alpha: 1) }
    )
    private static let douyinGraphite = ThemeTokens.dynamic(
        "platform.douyin",
        light: { NSColor(calibratedWhite: 0.16, alpha: 1) },
        dark: { NSColor(calibratedWhite: 0.88, alpha: 1) }
    )

    /// 全平台 — every platform added up — in a colour no platform uses: a blue-violet, apart from B站's blue, the two
    /// reds and 抖音's graphite (it used to be the label colour, the same near-black as 抖音).
    static let allPlatformsColor = ThemeTokens.dynamic(
        "platform.all",
        light: { NSColor(srgbRed: 0.42, green: 0.33, blue: 0.86, alpha: 1) },
        dark: { NSColor(srgbRed: 0.62, green: 0.55, blue: 1.00, alpha: 1) }
    )

    static func platformColor(_ platform: String?) -> NSColor {
        switch displayPlatformName(platform) {
        // Four main platforms, each near its own mark: B站 blue, YouTube its red, 小红书 a lighter red, 抖音 graphite
        // (its black-and-white logo). Two blues, or two identical reds, made lines and calendar chips ambiguous.
        case "小红书": return xiaohongshuRed
        case "抖音": return douyinGraphite
        case "TikTok": return NSColor.systemTeal
        case "B站": return NSColor(calibratedRed: 0.16, green: 0.56, blue: 0.96, alpha: 1)
        case "YouTube": return youtubeRed
        case "视频号": return .systemOrange
        case "公众号": return .systemGreen
        case "Instagram": return .systemPurple
        case "快手": return .systemOrange
        case "X": return .systemIndigo
        default: return .secondaryLabelColor
        }
    }

    static func extractIssueSummary(from body: String) -> String? {
        for line in body.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("期号：") {
                return trimmed
            }
        }
        return nil
    }

    /// `raised`: a top-level card on a page (white, soft shadow over the page's glow). Nested cards stay flat.
    static func makeCard(radius: CGFloat = ThemeTokens.Radius.lg, borderAlpha _: CGFloat = 0.09, filled: Bool = true, raised: Bool = false) -> ThemedGlassCard {
        let cardRadius: CGFloat
        switch radius {
        case ...ThemeTokens.Radius.sm: cardRadius = ThemeTokens.Radius.sm
        case ...ThemeTokens.Radius.md: cardRadius = ThemeTokens.Radius.md
        default: cardRadius = ThemeTokens.Radius.lg
        }
        let card = ThemedGlassCard(radius: cardRadius, filled: filled)
        card.raised = raised && filled
        return card
    }

    static func configureScrollView(_ scroll: NSScrollView) {
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
    }

    static func makeSectionTitle(_ text: String, size: CGFloat = 13) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = size == ThemeTokens.Typography.sectionTitle.pointSize ? ThemeTokens.Typography.sectionTitle : .systemFont(ofSize: size, weight: .semibold)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        return label
    }

    static func makeCaption(_ text: String, size: CGFloat = 11) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = captionFont(size: size)
        label.textColor = size <= 11 ? .tertiaryLabelColor : .secondaryLabelColor
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        return label
    }

    static func makeInlineCaption(
        _ text: String,
        size: CGFloat = 11,
        horizontalCompression: NSLayoutConstraint.Priority = .required
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = captionFont(size: size)
        label.textColor = size <= 11 ? .tertiaryLabelColor : .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentHuggingPriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(horizontalCompression, for: .horizontal)
        return label
    }

    private static func captionFont(size: CGFloat) -> NSFont {
        switch size {
        case ThemeTokens.Typography.caption.pointSize: return ThemeTokens.Typography.caption
        case ThemeTokens.Typography.secondary.pointSize: return ThemeTokens.Typography.secondary
        case ThemeTokens.Typography.body.pointSize: return ThemeTokens.Typography.body
        default: return .systemFont(ofSize: size)
        }
    }

    static func makeSymbolImageView(_ name: String, description: String, tint: NSColor) -> NSImageView {
        let view = NSImageView()
        let configuration = NSImage.SymbolConfiguration(pointSize: ThemeTokens.Typography.body.pointSize, weight: .regular)
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(configuration)
        view.contentTintColor = tint
        view.imageScaling = .scaleProportionallyDown
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 16),
            view.heightAnchor.constraint(equalToConstant: 16),
        ])
        return view
    }

    static func makeActionButton(_ title: String, target: AnyObject, action: Selector, prominent: Bool = false) -> NSButton {
        let button: NSButton = prominent
            ? AccentButton(title: title, target: target, action: action)
            : QuietButton(title: title, target: target, action: action)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    static func makeInlineButton(_ title: String, target: AnyObject, action: Selector) -> NSButton {
        let button = InlineActionButton(title: title, target: target, action: action)
        button.isBordered = false
        button.font = ThemeTokens.Typography.secondary
        button.contentTintColor = .controlAccentColor
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    static func makeMoreMenuButton(_ items: [NSMenuItem], toolTip: String = "更多操作") -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.bezelStyle = .rounded
        button.imagePosition = .imageOnly
        button.toolTip = toolTip
        button.setAccessibilityLabel(toolTip)
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        let face = NSMenuItem(title: toolTip, action: nil, keyEquivalent: "")
        face.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: toolTip)
        let menu = NSMenu(title: toolTip)
        menu.addItem(face)
        for item in items { menu.addItem(item) }
        button.menu = menu
        button.selectItem(at: 0)
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        return button
    }

    static func setItemControls(_ controls: [NSControl], hasSelection: Bool) {
        for control in controls {
            control.isEnabled = hasSelection
            if let button = control as? NSButton {
                button.toolTip = hasSelection ? nil : "先在左侧选一条内容"
            }
        }
    }

    static func makeFormField(label: String, control: NSView, spacing: CGFloat = 4) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        let title = NSTextField(labelWithString: label)
        title.font = ThemeTokens.Typography.caption
        title.textColor = .tertiaryLabelColor
        if let editor = (control as? NSScrollView)?.documentView as? NSTextView { editor.setAccessibilityTitleUIElement(title) }
        if control is NSControl { control.setAccessibilityTitleUIElement(title) }
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(control)
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    /// ScrollView backed by a FlippedView so stacked cards anchor cleanly from top without vertical stretching.
    static func makeScrollStack(spacing: CGFloat = 8, insets: NSEdgeInsets = NSEdgeInsets(top: 4, left: 2, bottom: 4, right: 2), maximumWidth: CGFloat? = nil) -> (NSScrollView, NSStackView) {
        let scroll = NSScrollView()
        configureScrollView(scroll)
        scroll.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        scroll.setContentCompressionResistancePriority(.init(249), for: .vertical)

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        pin(stack, inside: doc, insets: insets, maximumWidth: maximumWidth)
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        return (scroll, stack)
    }

    static let overviewWidth: CGFloat = 960
    static let overviewInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

    static func overviewTitle(_ title: String) -> NSStackView {
        let heading = NSTextField(labelWithString: title)
        heading.font = ThemeTokens.Typography.overviewTitle
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        let date = makeInlineCaption(formatter.string(from: Date()), size: 12)
        let column = NSStackView(views: [heading, date])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = ThemeTokens.Spacing.xs
        return column
    }

    static func addFullWidthRow(_ view: NSView, to stack: NSStackView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    /// `brand`: workspace-level empty states (nothing selected, nothing yet) show that workspace's 40 pt tile from
    /// `BrandGlyphs`; small inline ones (no shots, no notes) keep the quiet tertiary SF Symbol.
    /// `art`: a line drawing that draws itself (LineArtView) in place of the symbol or the brand tile.
    @MainActor
    static func makeEmptyState(symbol: String, brand: WorkspaceMode? = nil, art: LineArtView.Art? = nil, title: String, subtitle: String, actionTitle: String? = nil, target: AnyObject? = nil, action: Selector? = nil, actionProminent: Bool = true) -> NSView {
        let container = NSView()
        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .centerX
        col.spacing = ThemeTokens.Spacing.sm

        let img = NSImageView()
        if let brand {
            img.image = BrandGlyphs.tile(for: brand, size: 40)
            img.identifier = NSUserInterfaceItemIdentifier("empty-state.brand.\(brand.rawValue)")
            col.spacing = ThemeTokens.Spacing.md
        } else if let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
            img.image = sym.withSymbolConfiguration(cfg)
            img.contentTintColor = .tertiaryLabelColor
        }
        img.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = ThemeTokens.Typography.sectionTitle
        titleLbl.textColor = .labelColor
        titleLbl.alignment = .center
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let subLbl = NSTextField(labelWithString: subtitle)
        subLbl.font = ThemeTokens.Typography.secondary
        subLbl.textColor = .secondaryLabelColor
        subLbl.alignment = .center
        subLbl.lineBreakMode = .byWordWrapping
        subLbl.maximumNumberOfLines = 3
        subLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        if let art {
            col.addArrangedSubview(LineArtView(art, tint: BrandGlyphs.gradient(for: brand ?? .inbox).0))
            col.spacing = ThemeTokens.Spacing.md
        } else {
            col.addArrangedSubview(img)
        }
        col.addArrangedSubview(titleLbl)
        col.addArrangedSubview(subLbl)
        if let actionTitle, let target, let action {
            col.addArrangedSubview(makeActionButton(actionTitle, target: target, action: action, prominent: actionProminent))
        }
        col.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(col)
        NSLayoutConstraint.activate([
            col.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            col.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            col.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 8),
            col.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -8),
            col.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -28),
            col.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
        ])
        // Without a preferred width the 249-priority labels collapse to one glyph per line.
        let preferredWidth = col.widthAnchor.constraint(equalToConstant: 280)
        preferredWidth.priority = NSLayoutConstraint.Priority(480) // below window-size priorities so it never widens the window
        preferredWidth.isActive = true
        subLbl.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        return container
    }

    static func makeBodyParagraphStyle(lineSpacing: CGFloat = 6, paragraphSpacing: CGFloat = 8) -> NSMutableParagraphStyle {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        para.paragraphSpacing = paragraphSpacing
        return para
    }

    static func makeTextView(editable: Bool = true, font: NSFont = ThemeTokens.Typography.body, inset: NSSize = NSSize(width: 20, height: 16), lineSpacing: CGFloat = 6, paragraphSpacing: CGFloat = 8) -> (NSScrollView, NSTextView) {
        let scroll = ThemedScrollView()
        configureScrollView(scroll)
        scroll.drawsBackground = true

        let tv = NSTextView()
        tv.isEditable = editable
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = font
        tv.textColor = .labelColor
        tv.insertionPointColor = .controlAccentColor
        tv.drawsBackground = false
        tv.textContainerInset = inset
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        let para = makeBodyParagraphStyle(lineSpacing: lineSpacing, paragraphSpacing: paragraphSpacing)
        tv.defaultParagraphStyle = para
        tv.typingAttributes = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: para,
        ]
        scroll.documentView = tv
        return (scroll, tv)
    }

    static func makeDiffAttributedString(old: String, new: String) -> NSAttributedString {
        let lines = LineDiff.diff(old: old, new: new)
        let result = NSMutableAttributedString()
        let font = ThemeTokens.Typography.body
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        para.paragraphSpacing = 3
        for (idx, line) in lines.enumerated() {
            let prefix: String
            let fg: NSColor
            let bg: NSColor
            switch line.kind {
            case .added:
                prefix = "+ "
                fg = NSColor.systemGreen
                bg = NSColor.systemGreen.withAlphaComponent(0.14)
            case .removed:
                prefix = "- "
                fg = NSColor.systemRed
                bg = NSColor.systemRed.withAlphaComponent(0.14)
            case .context:
                prefix = "  "
                fg = NSColor.secondaryLabelColor
                bg = NSColor.clear
            }
            let raw = prefix + line.text + (idx == lines.count - 1 ? "" : "\n")
            result.append(NSAttributedString(string: raw, attributes: [
                .font: font,
                .foregroundColor: fg,
                .backgroundColor: bg,
                .paragraphStyle: para,
            ]))
        }
        if result.length == 0 {
            return NSAttributedString(string: "两个版本内容完全一致，暂无差异。", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para])
        }
        return result
    }

    static func formatMetricNumber(_ value: Int, compact: Bool = false) -> String {
        if compact, abs(value) >= 10_000 {
            let wan = Double(value) / 10_000.0
            let formatted = String(format: abs(wan) >= 100 ? "%.0f万" : "%.1f万", wan)
            return formatted.replacingOccurrences(of: ".0万", with: "万")
        }
        return ChineseNumberParser.format(value)
    }

    static func pin(_ child: NSView, inside parent: NSView, insets: NSEdgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16), maximumWidth: CGFloat? = nil) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -insets.bottom),
        ])
        if let maximumWidth {
            let availableWidth = child.widthAnchor.constraint(equalTo: parent.widthAnchor, constant: -(insets.left + insets.right))
            availableWidth.priority = .init(480)
            NSLayoutConstraint.activate([
                availableWidth,
                child.widthAnchor.constraint(lessThanOrEqualTo: parent.widthAnchor, constant: -(insets.left + insets.right)),
                child.widthAnchor.constraint(lessThanOrEqualToConstant: maximumWidth),
                child.centerXAnchor.constraint(equalTo: parent.centerXAnchor, constant: (insets.left - insets.right) / 2),
            ])
        } else {
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: insets.left),
                child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -insets.right),
            ])
        }
    }

    static func pinFill(_ child: NSView, inside parent: NSView) {
        pin(child, inside: parent, insets: NSEdgeInsetsZero)
    }
}

