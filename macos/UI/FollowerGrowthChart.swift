import AppKit

/// 今天's one chart: how many followers each platform gained since the first day of the range, one line per platform
/// in its color, starting from 0. Absolute totals stacked would be a flat band (a 1,000 gain on 200,000), so the
/// chart shows the gain — the thing that moves. A dot sits on a platform's line on each day it published a video;
/// hovering shows that day's numbers and titles, clicking a dot opens the video in 复盘.
final class FollowerGrowthChart: NSView {
    struct Series: Equatable {
        let platform: String
        let points: [FollowerTrendPoint]
    }

    struct WorkDot: Equatable {
        let platform: String
        let day: String
        let workID: String
        let title: String
    }

    var onOpenWork: ((String) -> Void)?
    private(set) var series: [Series] = []
    private(set) var dots: [WorkDot] = []
    private var dates: [String] = []
    /// Gain since the series' first known day, per date index; nil before the first value or on missing days.
    private(set) var gains: [[Int?]] = []
    private var hoverIndex: Int?
    /// A platform card is hovered: its line comes forward, the others fade.
    var highlightedPlatform: String? { didSet { if highlightedPlatform != oldValue { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?
    private let defaults: UserDefaults
    static let height: CGFloat = 168

    init(defaults: UserDefaults) {
        self.defaults = defaults
        super.init(frame: .zero)
        identifier = .init("cutloom.today.growth-chart")
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(series: [Series], dots: [WorkDot]) {
        self.series = series
        dates = series.first?.points.map(\.date) ?? []
        gains = series.map { Self.gains($0.points.map(\.followers)) }
        let days = Set(dates)
        self.dots = dots.filter { days.contains($0.day) && series.map(\.platform).contains($0.platform) }
        hoverIndex = nil
        let summary = zip(series, gains).compactMap { item, gain -> String? in
            guard let last = gain.last(where: { $0 != nil }) ?? nil else { return nil }
            return "\(PanelUI.displayPlatformName(item.platform)) \(Self.signed(last))"
        }
        setAccessibilityLabel(summary.isEmpty ? "涨粉曲线：还没有足够的数据" : "近 \(dates.count) 天涨粉：" + summary.joined(separator: "，"))
        needsDisplay = true
    }

    static func gains(_ values: [Int?]) -> [Int?] {
        guard let base = values.first(where: { $0 != nil }) ?? nil else { return values.map { _ in nil } }
        return values.map { $0.map { $0 - base } }
    }

    static func signed(_ value: Int) -> String { (value > 0 ? "+" : "") + PanelUI.formatMetricNumber(value) }

    // MARK: Geometry

    /// Room on the right for each line's 「小红书 +640」 (four platforms share two hues, so the name sits at the line),
    /// as wide as the widest label.
    private var labelColumn: CGFloat {
        let widths = zip(series, gains).compactMap { item, gain -> CGFloat? in
            guard let last = gain.last(where: { $0 != nil }) ?? nil else { return nil }
            return endLabel(item.platform, last, total: Self.latest(item), faded: false).size().width
        }
        return (widths.max() ?? 0) + 14
    }

    private var plot: NSRect {
        var rect = bounds.divided(atDistance: 18, from: .maxYEdge).remainder.insetBy(dx: 0, dy: 10)
        rect.origin.x += 8
        rect.size.width -= 8 + (hasLines ? labelColumn : 8)
        return rect
    }

    private var hasLines: Bool { gains.contains { $0.compactMap { $0 }.count >= 2 } }

    private var range: (low: Int, high: Int) {
        let values = gains.flatMap { $0.compactMap { $0 } }
        let low = min(0, values.min() ?? 0), high = max(1, values.max() ?? 1)
        let pad = max(1, (high - low) / 10)
        return (low - (low < 0 ? pad : 0), high + pad)
    }

    private func x(_ index: Int) -> CGFloat {
        dates.count < 2 ? plot.midX : plot.minX + plot.width * CGFloat(index) / CGFloat(dates.count - 1)
    }

    private func y(_ value: Int) -> CGFloat {
        let (low, high) = range
        return plot.maxY - plot.height * CGFloat(value - low) / CGFloat(max(1, high - low))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let zero = y(0)
        let baseline = NSBezierPath()
        baseline.move(to: NSPoint(x: plot.minX, y: zero))
        baseline.line(to: NSPoint(x: plot.maxX, y: zero))
        baseline.lineWidth = 1
        baseline.setLineDash([3, 3], count: 2, phase: 0)
        NSColor.separatorColor.setStroke()
        baseline.stroke()
        drawAxisLabels()

        guard hasLines else {
            Self.text("再记录一天，就能画出每个平台涨了多少", size: 12, color: .tertiaryLabelColor)
                .draw(at: NSPoint(x: plot.minX, y: zero - 22))
            return
        }
        // The highlighted platform last, on top; the rest fade while one is picked.
        let order = series.indices.sorted { (series[$0].platform == highlightedPlatform ? 1 : 0) < (series[$1].platform == highlightedPlatform ? 1 : 0) }
        for index in order {
            let faded = highlightedPlatform != nil && series[index].platform != highlightedPlatform
            drawLine(gains[index], color: PanelUI.platformColor(series[index].platform).withAlphaComponent(faded ? 0.22 : 1))
        }
        drawDots()
        drawEndLabels()
        if let hoverIndex { drawHover(hoverIndex) }
    }

    /// First day, a few days between (every day for a week, weekly for a month, every 15 days for 90), and 今天.
    private func drawAxisLabels() {
        guard !dates.isEmpty else { return }
        let size = ThemeTokens.Typography.caption.pointSize
        let last = dates.count - 1
        let step = dates.count <= 8 ? 1 : dates.count <= 31 ? 7 : 15
        var taken: [ClosedRange<CGFloat>] = []
        let indices = [last, 0] + stride(from: last - step, to: 0, by: -step)
        for index in indices {
            let label = Self.text(index == last && dates.count > 1 ? "今天" : Self.shortDay(dates[index], compact: index != 0),
                                  size: size, color: .tertiaryLabelColor)
            let width = label.size().width
            let left = index == 0 ? plot.minX : index == last ? plot.maxX - width : x(index) - width / 2
            let span = (left - 10)...(left + width + 10)
            guard !taken.contains(where: { $0.overlaps(span) }) else { continue }
            taken.append(span)
            label.draw(at: NSPoint(x: left, y: bounds.maxY - 15))
        }
    }

    /// The platform's follower count on its last known day — the line shows growth, the label also says where it stands.
    static func latest(_ series: Series) -> Int? { series.points.last(where: { $0.followers != nil })?.followers }

    private func endLabel(_ platform: String, _ gain: Int, total: Int?, faded: Bool) -> NSAttributedString {
        let color = PanelUI.platformColor(platform).withAlphaComponent(faded ? 0.35 : 1)
        let text = NSMutableAttributedString(attributedString: Self.text("● ", size: 8, color: color))
        text.append(Self.text(PanelUI.displayPlatformName(platform) + " ", size: 11, color: faded ? .tertiaryLabelColor : .secondaryLabelColor))
        if let total {
            text.append(Self.text(PanelUI.formatMetricNumber(total, compact: true) + " ", size: 11,
                                  color: faded ? .tertiaryLabelColor : .secondaryLabelColor))
        }
        text.append(Self.text(Self.signed(gain), size: 11, color: faded ? .tertiaryLabelColor : .labelColor, weight: .semibold))
        return text
    }

    /// 「● 小红书 5.1万 +640」 at each line's end, nudged apart so close lines don't overprint.
    private func drawEndLabels() {
        var labels: [(y: CGFloat, text: NSAttributedString)] = []
        for (index, item) in series.enumerated() {
            guard let last = gains[index].last(where: { $0 != nil }) ?? nil else { continue }
            let faded = highlightedPlatform != nil && item.platform != highlightedPlatform
            labels.append((y(last) - 7, endLabel(item.platform, last, total: Self.latest(item), faded: faded)))
        }
        labels.sort { $0.y < $1.y }
        for index in labels.indices.dropFirst() where labels[index].y - labels[index - 1].y < 15 {
            labels[index].y = labels[index - 1].y + 15
        }
        if let overflow = labels.last.map({ $0.y + 15 - plot.maxY }), overflow > 0 {
            for index in labels.indices { labels[index].y -= overflow }
        }
        for label in labels { label.text.draw(at: NSPoint(x: plot.maxX + 10, y: label.y)) }
    }

    private func drawLine(_ values: [Int?], color: NSColor) {
        let path = NSBezierPath()
        var segmentStart: NSPoint?
        var area = NSBezierPath()
        for (index, value) in values.enumerated() {
            guard let value else { segmentStart = nil; continue }
            let point = NSPoint(x: x(index), y: y(value))
            if segmentStart == nil {
                path.move(to: point)
                area = NSBezierPath()
                area.move(to: NSPoint(x: point.x, y: y(0)))
                area.line(to: point)
                segmentStart = point
            } else {
                path.line(to: point)
                area.line(to: point)
            }
            if index == values.count - 1 || values[index + 1] == nil {
                area.line(to: NSPoint(x: point.x, y: y(0)))
                area.close()
                color.withAlphaComponent(0.035).setFill()
                area.fill()
            }
        }
        path.lineWidth = 2
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
        if let lastIndex = values.lastIndex(where: { $0 != nil }), let last = values[lastIndex] {
            // Days after the latest record: a dashed line at that level, so a video posted since sits on something.
            if lastIndex < values.count - 1 {
                let pending = NSBezierPath()
                pending.move(to: NSPoint(x: x(lastIndex), y: y(last)))
                pending.line(to: NSPoint(x: x(values.count - 1), y: y(last)))
                pending.lineWidth = 1.5
                pending.setLineDash([2, 4], count: 2, phase: 0)
                color.withAlphaComponent(0.6).setStroke()
                pending.stroke()
            }
            let end = NSRect(x: x(lastIndex) - 3, y: y(last) - 3, width: 6, height: 6)
            color.setFill()
            NSBezierPath(ovalIn: end).fill()
        }
    }

    private func dotRects() -> [(WorkDot, NSRect)] {
        dots.compactMap { dot in
            guard let seriesIndex = series.firstIndex(where: { $0.platform == dot.platform }),
                  let dayIndex = dates.firstIndex(of: dot.day),
                  let value = gains[seriesIndex][dayIndex] ?? gains[seriesIndex][..<dayIndex].last(where: { $0 != nil }) ?? nil else { return nil }
            return (dot, NSRect(x: x(dayIndex) - 4, y: y(value) - 4, width: 8, height: 8))
        }
    }

    private func drawDots() {
        for (dot, rect) in dotRects() {
            let ring = NSBezierPath(ovalIn: rect)
            ThemeTokens.cardSurface.setFill()
            ring.fill()
            ring.lineWidth = 1.5
            let faded = highlightedPlatform != nil && dot.platform != highlightedPlatform
            PanelUI.platformColor(dot.platform).withAlphaComponent(faded ? 0.25 : 1).setStroke()
            ring.stroke()
        }
    }

    private func drawHover(_ index: Int) {
        let guide = NSBezierPath()
        guide.move(to: NSPoint(x: x(index), y: plot.minY))
        guide.line(to: NSPoint(x: x(index), y: plot.maxY))
        guide.lineWidth = 1
        NSColor.tertiaryLabelColor.setStroke()
        guide.stroke()

        var lines: [NSAttributedString] = [Self.text(Self.shortDay(dates[index]), size: 11, color: .secondaryLabelColor)]
        for (seriesIndex, item) in series.enumerated() {
            guard let value = gains[seriesIndex][index] else { continue }
            let line = NSMutableAttributedString(attributedString: Self.text("● ", size: 9, color: PanelUI.platformColor(item.platform)))
            line.append(Self.text("\(PanelUI.displayPlatformName(item.platform))  \(Self.signed(value))", size: 12, color: .labelColor))
            lines.append(line)
        }
        for dot in dots where dot.day == dates[index] {
            lines.append(Self.text("▶ " + Self.clip(dot.title, 18), size: 11, color: .secondaryLabelColor))
        }
        let width = (lines.map { $0.size().width }.max() ?? 0) + 20
        let height = CGFloat(lines.count) * 17 + 12
        var box = NSRect(x: x(index) + 10, y: plot.minY, width: width, height: height)
        if box.maxX > bounds.maxX { box.origin.x = x(index) - 10 - width }
        let background = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.withAlphaComponent(0.96).setFill()
        background.fill()
        NSColor.separatorColor.setStroke()
        background.lineWidth = 0.5
        background.stroke()
        for (offset, line) in lines.enumerated() {
            line.draw(at: NSPoint(x: box.minX + 10, y: box.minY + 6 + CGFloat(offset) * 17))
        }
    }

    // MARK: Interaction

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved],
                                  owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) {
        hoverIndex = nil
        needsDisplay = true
    }

    private func hover(at point: NSPoint) {
        guard dates.count > 1 else { return }
        let next = max(0, min(dates.count - 1, Int(((point.x - plot.minX) / plot.width * CGFloat(dates.count - 1)).rounded())))
        guard next != hoverIndex else { return }
        hoverIndex = next
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = dotRects().first(where: { $0.1.insetBy(dx: -6, dy: -6).contains(point) }) { onOpenWork?(hit.0.workID) }
    }

    /// Test hook: the first dot's work, opened as a click on it would.
    @discardableResult
    func openFirstDotForTest() -> Bool {
        guard let first = dotRects().first else { return false }
        onOpenWork?(first.0.workID)
        return true
    }

    var dotCountForTest: Int { dotRects().count }

    // MARK: Text

    private static func text(_ string: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
                                                        .foregroundColor: color])
    }

    /// 「8月23日」, or 「8/23」 for the ticks between the ends.
    private static func shortDay(_ day: String, compact: Bool = false) -> String {
        let parts = day.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let date = Int(parts[2]) else { return day }
        return compact ? "\(month)/\(date)" : "\(month)月\(date)日"
    }

    /// The gain across what the range has: latest minus earliest record, and the earliest day when the range starts
    /// later than its first day (tracking began midway). nil with fewer than two records.
    static func rangeGain(_ points: [FollowerTrendPoint]) -> (gain: Int, since: String?)? {
        guard let first = points.firstIndex(where: { $0.followers != nil }),
              let last = points.lastIndex(where: { $0.followers != nil }), last > first,
              let start = points[first].followers, let end = points[last].followers else { return nil }
        return (end - start, first == 0 ? nil : shortDay(points[first].date))
    }

    private static func clip(_ text: String, _ limit: Int) -> String { text.count > limit ? String(text.prefix(limit)) + "…" : text }
}
