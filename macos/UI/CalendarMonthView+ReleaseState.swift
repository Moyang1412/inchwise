import AppKit

/// 排期日历的发布状态 (learned from maitian's calendar): a chip says not only when something goes out but where it
/// stands. One drawing routine for the month cells, the week grid and the legend swatches, so they never drift apart.
///
/// - 已定时: the platform tint wash + solid leading bar (the original chip; the common case stays the familiar one).
/// - 已发布: same wash, a ✓ before the title and the play count after it; quieter bar, it is done.
/// - 等你点发布: orange hairline outline + orange bar + 「待发」 — the one state that needs the user.
/// - 计划中: hollow, dashed platform outline, secondary title — not yet committed to a time slot on the platform.
/// - 异常: red wash + red bar + 「!」.
enum ReleaseChipStyle {
    static let order: [ReleaseCalendarState] = [.published, .scheduled, .awaitingUser, .planned, .failed]

    static func title(_ state: ReleaseCalendarState) -> String {
        switch state {
        case .published: return "已发布"
        case .scheduled: return "已定时"
        case .awaitingUser: return "等你点发布"
        case .planned: return "计划中"
        case .failed: return "异常"
        }
    }

    static func drawBackground(_ state: ReleaseCalendarState, in rect: NSRect, tint: NSColor, isPast: Bool, radius: CGFloat) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let bar = NSBezierPath(roundedRect: NSRect(x: rect.minX, y: rect.minY, width: 2.5, height: rect.height), xRadius: 1.25, yRadius: 1.25)
        let wash: CGFloat = isPast ? 0.08 : 0.16
        switch state {
        case .scheduled:
            tint.withAlphaComponent(wash).setFill(); shape.fill()
            tint.withAlphaComponent(isPast ? 0.5 : 1).setFill(); bar.fill()
        case .published:
            tint.withAlphaComponent(wash).setFill(); shape.fill()
            tint.withAlphaComponent(0.45).setFill(); bar.fill()
        case .awaitingUser:
            NSColor.systemOrange.withAlphaComponent(0.12).setFill(); shape.fill()
            let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            outline.lineWidth = 1
            NSColor.systemOrange.withAlphaComponent(0.85).setStroke(); outline.stroke()
            NSColor.systemOrange.setFill(); bar.fill()
        case .planned:
            let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            outline.lineWidth = 1
            outline.setLineDash([3, 2], count: 2, phase: 0)
            tint.withAlphaComponent(isPast ? 0.3 : 0.6).setStroke(); outline.stroke()
        case .failed:
            NSColor.systemRed.withAlphaComponent(0.14).setFill(); shape.fill()
            NSColor.systemRed.setFill(); bar.fill()
        }
    }

    /// Prefix glyph/word and suffix (播放) added around the chip's 「time title」 label.
    static func decorate(_ label: NSMutableAttributedString, info: ReleaseCalendarInfo, tint: NSColor, size: CGFloat = 10) {
        let strong = NSFont.systemFont(ofSize: size, weight: .semibold)
        func prefix(_ text: String, _ color: NSColor) {
            label.insert(NSAttributedString(string: text + " ", attributes: [.font: strong, .foregroundColor: color]), at: 0)
        }
        switch info.state {
        case .published: prefix("✓", tint)
        case .awaitingUser: prefix("待发", .systemOrange)
        case .failed: prefix("!", .systemRed)
        case .planned:
            label.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: 0, length: label.length))
        case .scheduled: break
        }
        if info.state == .published, let views = info.views {
            label.append(NSAttributedString(string: " · " + PanelUI.formatMetricNumber(views, compact: true), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
    }
}

extension CalendarMonthView {
    /// State for one chip, asked of the store only for chips that are actually drawn, and cached until the entries change.
    func releaseInfo(for entry: CalendarScheduleEntry) -> ReleaseCalendarInfo {
        let key = "\(entry.itemID)::\(entry.platform)"
        if let cached = releaseInfoCache[key] { return cached }
        let info = releaseInfoProvider?(entry.itemID, entry.platform) ?? ReleaseCalendarInfo(state: .scheduled, views: nil)
        releaseInfoCache[key] = info
        return info
    }

    /// Background + label for a chip in either layout. `time` is already formatted ("" for none).
    func drawEntryChip(_ entry: CalendarScheduleEntry, in rect: NSRect, time: String, isPast: Bool, radius: CGFloat, textHeight: CGFloat? = nil) {
        let info = releaseInfo(for: entry)
        let tint = PanelUI.platformColor(entry.platform)
        ReleaseChipStyle.drawBackground(info.state, in: rect, tint: tint, isPast: isPast, radius: radius)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let label = NSMutableAttributedString()
        if !time.isEmpty {
            label.append(NSAttributedString(string: time + " ", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        label.append(NSAttributedString(string: entry.title, attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: isPast ? NSColor.secondaryLabelColor : NSColor.labelColor,
        ]))
        ReleaseChipStyle.decorate(label, info: info, tint: tint)
        label.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: label.length))
        let textH = ceil(label.size().height)
        let lineBox = min(rect.height, textHeight ?? rect.height)
        let textRect = NSRect(x: rect.minX + 6, y: rect.minY + max(1, (lineBox - textH) / 2), width: max(0, rect.width - 9), height: textH)
        label.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        renderedChipStates.append(info.state)
    }
}

/// The key under the calendar: one swatch per state, drawn by the same routine as the chips.
final class ReleaseStateLegend: NSStackView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .horizontal
        alignment = .centerY
        spacing = ThemeTokens.Spacing.sm + 2
        translatesAutoresizingMaskIntoConstraints = false
        identifier = NSUserInterfaceItemIdentifier("schedule.release-state-legend")
        for state in ReleaseChipStyle.order {
            let item = NSStackView(views: [Swatch(state: state), PanelUI.makeInlineCaption(ReleaseChipStyle.title(state), size: 11)])
            item.spacing = 5
            item.alignment = .centerY
            addArrangedSubview(item)
            // Narrow windows drop the trailing swatches instead of widening the window; the a11y label keeps all.
            setVisibilityPriority(.detachOnlyIfNecessary, for: item)
        }
        setClippingResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("发布状态图例：" + ReleaseChipStyle.order.map(ReleaseChipStyle.title).joined(separator: "、"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var titlesForTest: [String] { ReleaseChipStyle.order.map(ReleaseChipStyle.title) }

    private final class Swatch: NSView {
        let state: ReleaseCalendarState
        init(state: ReleaseCalendarState) {
            self.state = state
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            widthAnchor.constraint(equalToConstant: 18).isActive = true
            heightAnchor.constraint(equalToConstant: 11).isActive = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            let tint = NSColor.controlAccentColor
            ReleaseChipStyle.drawBackground(state, in: bounds, tint: tint, isPast: false, radius: 3)
            let glyph: (String, NSColor)? = switch state {
            case .published: ("✓", tint)
            case .failed: ("!", .systemRed)
            default: nil
            }
            guard let glyph else { return }
            let text = NSAttributedString(string: glyph.0, attributes: [
                .font: NSFont.systemFont(ofSize: 8, weight: .bold), .foregroundColor: glyph.1,
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2 + 1, y: bounds.midY - size.height / 2))
        }
    }
}
