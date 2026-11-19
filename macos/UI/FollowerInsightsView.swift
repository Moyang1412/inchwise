import AppKit

/// 今天 › 数据解读: the conclusions behind the charts, in sentences (learned from maitian's 数据分析).
/// Each row: a small tinted tag (涨粉 / 发布日 / 播放 / 互动) + one sentence with its numbers and names in semibold.
/// Hidden when there is nothing worth saying — no placeholder sentences.
final class FollowerInsightsView: NSView {
    private let stack = NSStackView()
    private(set) var renderedInsights: [FollowerInsight] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let title = PanelUI.makeSectionTitle("数据解读")
        let note = PanelUI.makeInlineCaption("按近 7 天的数据自动算，不联网")
        note.textColor = .tertiaryLabelColor
        let header = NSStackView(views: [title, NSView(), note])
        header.alignment = .firstBaseline
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ThemeTokens.Spacing.sm
        let card = PanelUI.makeCard()
        PanelUI.pin(stack, inside: card, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        let column = NSStackView(views: [header, card])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = ThemeTokens.Spacing.sm
        header.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        card.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        PanelUI.pinFill(column, inside: self)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(_ insights: [FollowerInsight]) {
        guard insights != renderedInsights else { return }
        renderedInsights = insights
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        isHidden = insights.isEmpty
        for (index, insight) in insights.enumerated() {
            if index > 0 {
                let divider = ThemedLayerView()
                divider.dynamicBackgroundProvider = { .separatorColor }
                divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                PanelUI.addFullWidthRow(divider, to: stack)
            }
            PanelUI.addFullWidthRow(makeRow(insight), to: stack)
        }
    }

    static func tint(for kind: FollowerInsight.Kind) -> NSColor {
        switch kind {
        case .gain: return .systemGreen
        case .publishDay: return .systemOrange
        case .views: return .systemBlue
        case .engagement: return .systemPurple
        }
    }

    /// The sentence with every `emphasis` fragment in semibold label colour; the rest secondary.
    static func attributedText(_ insight: FollowerInsight) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 13 * 1.5
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph,
        ]
        let text = NSMutableAttributedString(string: insight.text, attributes: base)
        let nsText = insight.text as NSString
        var searchFrom = 0
        for fragment in insight.emphasis where !fragment.isEmpty {
            let range = nsText.range(of: fragment, options: [], range: NSRange(location: searchFrom, length: nsText.length - searchFrom))
            guard range.location != NSNotFound else { continue }
            text.addAttributes([
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor,
            ], range: range)
            searchFrom = range.location + range.length
        }
        return text
    }

    private func makeRow(_ insight: FollowerInsight) -> NSView {
        let tint = Self.tint(for: insight.kind)
        let tag = PillLabel(text: insight.tag, tint: tint)
        let sentence = NSTextField(wrappingLabelWithString: "")
        sentence.attributedStringValue = Self.attributedText(insight)
        sentence.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [tag, sentence])
        row.alignment = .firstBaseline
        row.spacing = ThemeTokens.Spacing.md
        return row
    }
}

/// A small rounded tag: tinted text on a 14 % wash of the same tint.
final class PillLabel: NSView {
    private let label: NSTextField
    private let tint: NSColor
    var text: String { label.stringValue }

    init(text: String, tint: NSColor, digits: Bool = false) {
        self.tint = tint
        label = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        label.font = digits ? NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold) : NSFont.systemFont(ofSize: 11, weight: .semibold)
        label.textColor = tint
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var firstBaselineOffsetFromTop: CGFloat { 2 + label.firstBaselineOffsetFromTop }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
        tint.withAlphaComponent(0.14).setFill()
        shape.fill()
    }
}
