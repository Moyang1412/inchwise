import AppKit

final class MetricCardView: ThemedLayerView {
    private let accentView = ThemedLayerView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "—")
    private let captionLabel = NSTextField(labelWithString: "")
    private let accentColor: NSColor

    init(title: String, value: String = "—", caption: String = "") {
        let accents: [NSColor] = [ThemeTokens.brandBlue, ThemeTokens.brandCoral, ThemeTokens.brandViolet, .systemTeal]
        self.accentColor = accents[abs(title.hashValue) % accents.count]
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusValue = 14
        borderWidthValue = 0.75
        layer?.masksToBounds = true
        dynamicBackgroundProvider = { ThemeTokens.cardSurface }
        dynamicBorderProvider = { ThemeTokens.hairlineBorder }

        accentView.translatesAutoresizingMaskIntoConstraints = false
        accentView.cornerRadiusValue = 1.5
        let barColor = accentColor
        accentView.dynamicBackgroundProvider = { barColor.withAlphaComponent(0.90) }
        addSubview(accentView)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        valueLabel.stringValue = value
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 25, weight: .bold)
        valueLabel.textColor = .labelColor
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.maximumNumberOfLines = 1
        valueLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        captionLabel.stringValue = caption
        captionLabel.font = .systemFont(ofSize: 11)
        captionLabel.textColor = .tertiaryLabelColor
        captionLabel.lineBreakMode = .byTruncatingTail
        captionLabel.maximumNumberOfLines = 1
        captionLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.init(249), for: .horizontal)

        addSubview(titleLabel)
        addSubview(valueLabel)
        addSubview(captionLabel)
        NSLayoutConstraint.activate([
            accentView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            accentView.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            accentView.widthAnchor.constraint(equalToConstant: 24),
            accentView.heightAnchor.constraint(equalToConstant: 3),

            titleLabel.leadingAnchor.constraint(equalTo: accentView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            titleLabel.centerYAnchor.constraint(equalTo: accentView.centerYAnchor),

            valueLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            valueLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),

            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            captionLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            captionLabel.topAnchor.constraint(equalTo: valueLabel.bottomAnchor, constant: 4),
            captionLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -11),

            heightAnchor.constraint(greaterThanOrEqualToConstant: 92),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(value: String, caption: String) {
        valueLabel.stringValue = value
        captionLabel.stringValue = caption
    }
}
