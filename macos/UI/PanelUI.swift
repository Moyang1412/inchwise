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
        case "ready": return ("就绪", .systemTeal)
        case "scheduled": return ("已排期", .systemIndigo)
        case "published": return ("已发布", .systemGreen)
        case "staged": return ("已预备", .systemTeal)
        case "planned": return ("已计划", .systemIndigo)
        default: return (status, .secondaryLabelColor)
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
        return trimmed
    }

    static func platformColor(_ platform: String?) -> NSColor {
        switch displayPlatformName(platform) {
        case "小红书": return NSColor(calibratedRed: 0.96, green: 0.28, blue: 0.38, alpha: 1)
        case "抖音": return NSColor.systemCyan
        case "TikTok": return NSColor.systemTeal
        case "B站": return NSColor(calibratedRed: 0.16, green: 0.56, blue: 0.96, alpha: 1)
        case "YouTube": return .systemRed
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

    static func makeCard(radius: CGFloat = ThemeTokens.Radius.md, borderAlpha _: CGFloat = 0.09) -> ThemedGlassCard {
        ThemedGlassCard(radius: min(radius, ThemeTokens.Radius.lg), borderWidth: 0.75)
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
        label.font = NSFont.systemFont(ofSize: size, weight: .semibold)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        return label
    }

    static func makeCaption(_ text: String, size: CGFloat = 11.5) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: size)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        return label
    }

    static func makeInlineCaption(
        _ text: String,
        size: CGFloat = 11.5,
        horizontalCompression: NSLayoutConstraint.Priority = .required
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: size)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentHuggingPriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(horizontalCompression, for: .horizontal)
        return label
    }

    static func makeActionButton(_ title: String, target: AnyObject, action: Selector, prominent: Bool = false) -> NSButton {
        let button: NSButton = prominent
            ? AccentButton(title: title, target: target, action: action)
            : QuietButton(title: title, target: target, action: action)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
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
        title.font = .systemFont(ofSize: 11, weight: .medium)
        title.textColor = .secondaryLabelColor
        if let editor = (control as? NSScrollView)?.documentView as? NSTextView { editor.setAccessibilityTitleUIElement(title) }
        if control is NSControl { control.setAccessibilityTitleUIElement(title) }
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(control)
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    /// ScrollView backed by a FlippedView so stacked cards anchor cleanly from top without vertical stretching.
    static func makeScrollStack(spacing: CGFloat = 8, insets: NSEdgeInsets = NSEdgeInsets(top: 4, left: 2, bottom: 4, right: 2)) -> (NSScrollView, NSStackView) {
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
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)

        NSLayoutConstraint.activate([
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: insets.top),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: insets.left),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -insets.right),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -insets.bottom),
        ])
        return (scroll, stack)
    }

    static func addFullWidthRow(_ view: NSView, to stack: NSStackView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    static func makeEmptyState(symbol: String, title: String, subtitle: String, actionTitle: String? = nil, target: AnyObject? = nil, action: Selector? = nil) -> NSView {
        let container = NSView()
        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .centerX
        col.spacing = 6

        let img = NSImageView()
        if let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 22, weight: .light)
            img.image = sym.withSymbolConfiguration(cfg)
        }
        img.contentTintColor = .tertiaryLabelColor
        img.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLbl.textColor = .secondaryLabelColor
        titleLbl.alignment = .center
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let subLbl = NSTextField(labelWithString: subtitle)
        subLbl.font = .systemFont(ofSize: 11.5)
        subLbl.textColor = .tertiaryLabelColor
        subLbl.alignment = .center
        subLbl.lineBreakMode = .byWordWrapping
        subLbl.maximumNumberOfLines = 3
        subLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        col.addArrangedSubview(img)
        col.addArrangedSubview(titleLbl)
        col.addArrangedSubview(subLbl)
        if let actionTitle, let target, let action {
            col.addArrangedSubview(makeActionButton(actionTitle, target: target, action: action, prominent: true))
        }
        col.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(col)
        NSLayoutConstraint.activate([
            col.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            col.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            col.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 8),
            col.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -8),
            col.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -28),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
        ])
        // Without a preferred width the 249-priority labels collapse to one glyph per line.
        let preferredWidth = col.widthAnchor.constraint(equalToConstant: 300)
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

    static func makeTextView(editable: Bool = true, font: NSFont = .systemFont(ofSize: 14), inset: NSSize = NSSize(width: 20, height: 16), lineSpacing: CGFloat = 6, paragraphSpacing: CGFloat = 8) -> (NSScrollView, NSTextView) {
        let scroll = ThemedScrollView()
        configureScrollView(scroll)
        scroll.drawsBackground = true

        let tv = NSTextView()
        tv.isEditable = editable
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = font
        tv.textColor = .labelColor
        tv.insertionPointColor = ThemeTokens.brandBlue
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
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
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

    static func pin(_ child: NSView, inside parent: NSView, insets: NSEdgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor, constant: insets.top),
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -insets.right),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -insets.bottom),
        ])
    }

    static func pinFill(_ child: NSView, inside parent: NSView) {
        pin(child, inside: parent, insets: NSEdgeInsetsZero)
    }
}

