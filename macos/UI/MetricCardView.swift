import AppKit

final class MetricCardView: NSStackView {
    private let valueLabel = PanelUI.makeInlineCaption("", horizontalCompression: .defaultLow)
    private let captionLabel = PanelUI.makeInlineCaption("", horizontalCompression: .defaultLow)

    init(title: String, value: String = "—", caption: String = "") {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = ThemeTokens.Spacing.xs
        let titleLabel = PanelUI.makeInlineCaption(title, horizontalCompression: .defaultLow)
        titleLabel.setAccessibilityRole(.staticText)
        valueLabel.font = ThemeTokens.Typography.statistic
        valueLabel.textColor = .labelColor
        addArrangedSubview(valueLabel)
        addArrangedSubview(titleLabel)
        addArrangedSubview(captionLabel)
        update(value: value, caption: caption)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(value: String, caption: String = "") {
        valueLabel.stringValue = value
        valueLabel.toolTip = value
        captionLabel.stringValue = caption
        captionLabel.toolTip = caption
        captionLabel.isHidden = caption.isEmpty
    }
}
