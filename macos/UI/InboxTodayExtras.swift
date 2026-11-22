import AppKit

/// 今天 › header: four quiet status pills — 粉丝数据 / TikHub / 侧车 / 待审 — so "is data flowing?" is answered
/// without opening 设置 or 账号. Each is a borderless button; the tooltip says how it was judged.
final class SystemHealthBar: NSStackView {
    var onActivate: ((String) -> Void)?
    private(set) var rendered: SystemHealth?
    /// Show only what needs a look (orange); all-clear stays quiet instead of four grey dots.
    var showsOnlyAttention = false { didSet { if showsOnlyAttention != oldValue, let health = rendered { rendered = nil; update(health) } } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .horizontal
        alignment = .centerY
        spacing = ThemeTokens.Spacing.md
        identifier = NSUserInterfaceItemIdentifier("today.health")
        setAccessibilityRole(.group)
        setAccessibilityLabel("系统状态")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func tint(_ level: SystemHealth.Level) -> NSColor {
        switch level {
        case .ok: return .systemGreen
        case .attention: return .systemOrange
        case .off: return .tertiaryLabelColor
        }
    }

    func update(_ health: SystemHealth) {
        guard health != rendered else { return }
        rendered = health
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for signal in health.signals where !showsOnlyAttention || signal.level == .attention {
            let button = NSButton(title: "", target: self, action: #selector(activate(_:)))
            button.isBordered = false
            button.setButtonType(.momentaryChange)
            button.identifier = NSUserInterfaceItemIdentifier(signal.id)
            button.attributedTitle = Self.title(signal)
            button.toolTip = signal.help
            button.setAccessibilityLabel("\(signal.title)：\(signal.detail)")
            addArrangedSubview(button)
        }
    }

    static func title(_ signal: SystemHealth.Signal) -> NSAttributedString {
        let text = NSMutableAttributedString(string: "● ", attributes: [
            .font: NSFont.systemFont(ofSize: 9), .foregroundColor: tint(signal.level), .baselineOffset: 1,
        ])
        text.append(NSAttributedString(string: signal.title + " ", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        text.append(NSAttributedString(string: signal.detail, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: signal.level == .attention ? .semibold : .regular),
            .foregroundColor: signal.level == .off ? NSColor.tertiaryLabelColor : NSColor.labelColor,
        ]))
        return text
    }

    @objc private func activate(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onActivate?(id)
    }
}
