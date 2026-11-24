import AppKit

/// 今天's one chart, in one of two modes: 增量 — one line per platform in its color, followers gained since the range's
/// first day, every line starting from 0 (the thing that moves); 总量 — one line of the follower count itself, all
/// platforms together (or the platform whose card is hovered), on an axis fitted to that line with labelled gridlines.
/// Four platforms on one count axis would be four flat lines; one line fitted to its own range shows how it moved.
/// A dot sits on a platform's line on each day it published a video; hovering shows that day's numbers and titles,
/// clicking a dot opens the video in 复盘. Under the lines, a strip of daily bars (as in a platform's peek): how much
/// the followers moved each day — all platforms shown together, or the hovered platform's alone.
final class FollowerGrowthChart: NSView {
    struct Series: Equatable {
        let platform: String
        let points: [FollowerTrendPoint]
        var deltas: [Int?] = []   // each point's change from the day before (nil where either day has no count)
    }

    struct WorkDot: Equatable {
        let platform: String
        let day: String
        let workID: String
        let title: String
    }

    enum Mode: Int { case gain = 0, total = 1 }

    var onOpenWork: ((String) -> Void)?
    var mode: Mode = .gain {
        didSet {
            guard mode != oldValue else { return }
            hoverIndex = nil
            updateAccessibility()
            if window != nil { Motion.crossfade(self, duration: Motion.quick) }; needsDisplay = true
        }
    }
    private(set) var series: [Series] = []
    private(set) var dots: [WorkDot] = []
    private var dates: [String] = []
    /// Gain since the series' first known day, per date index; nil before the first value or on missing days.
    private(set) var gains: [[Int?]] = []
    /// Follower counts per date index (nil on missing days).
    private var totals: [[Int?]] = []
    /// All platforms together per date index, for 总量.
    private var allTotals: [Int?] = []
    /// 总量's one line: the hovered platform's counts, else all platforms together.
    private var totalLine: (name: String, color: NSColor, values: [Int?]) {
        if let highlightedPlatform, let index = series.firstIndex(where: { $0.platform == highlightedPlatform }) {
            return (PanelUI.displayPlatformName(highlightedPlatform), PanelUI.platformColor(highlightedPlatform), totals[index])
        }
        return ("全平台", PanelUI.allPlatformsColor, allTotals)
    }
    /// What the lines draw in the current mode (总量: the one line).
    var plotted: [[Int?]] { mode == .gain ? gains : [totalLine.values] }
    private var hoverIndex: Int?
    /// A platform card is hovered: its line comes forward, the others fade.
    var highlightedPlatform: String? {
        didSet {
            guard highlightedPlatform != oldValue else { return }
            if mode == .total { hoverIndex = nil }
            updateAccessibility()
            if window != nil { Motion.crossfade(self, duration: Motion.quick) }; needsDisplay = true
        }
    }
    private var trackingArea: NSTrackingArea?
    private let defaults: UserDefaults
    static let height: CGFloat = 198
    private static let barStrip: CGFloat = 30

    init(defaults: UserDefaults) {
        self.defaults = defaults
        super.init(frame: .zero)
        identifier = .init("inchwise.today.growth-chart")
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// `allDeltas`: the 全平台 line's day-to-day change (FollowerTrend.dailyDeltas), for its bars in 总量.
    func update(series: [Series], dots: [WorkDot], all: [FollowerTrendPoint] = [], allDeltas: [Int?] = []) {
        self.series = series
        allTotals = all.map(\.followers)
        self.allDeltas = allDeltas
        dates = (series.first?.points ?? all).map(\.date)
        // The strip is kept for the whole dataset, so picking a platform or mode never makes the lines jump.
        reservesBarStrip = (series.flatMap(\.deltas) + allDeltas).contains { $0 != nil }
        gains = series.map { Self.gains($0.points.map(\.followers)) }
        totals = series.map { $0.points.map(\.followers) }
        let days = Set(dates)
        self.dots = dots.filter { days.contains($0.day) && series.map(\.platform).contains($0.platform) }
        dataGeneration &+= 1
        hoverIndex = nil
        updateAccessibility()
        if window != nil, dataGeneration > 1 { Motion.crossfade(self, duration: Motion.quick) }; needsDisplay = true
    }

    private func updateAccessibility() {
        let summary = zip(series, gains).compactMap { item, gain -> String? in
            guard let last = gain.last(where: { $0 != nil }) ?? nil else { return nil }
            let total = Self.latest(item).map { " 共 \(PanelUI.formatMetricNumber($0))" } ?? ""
            return "\(PanelUI.displayPlatformName(item.platform))\(total) \(Self.signed(last))"
        }
        let what = mode == .gain ? "涨粉" : "粉丝总量"
        let latest = (bars.values.last ?? nil).map { "，最近一天\(highlightedPlatform.map(PanelUI.displayPlatformName) ?? "") \(Self.signed($0))" } ?? ""
        setAccessibilityLabel(summary.isEmpty ? "\(what)曲线：还没有足够的数据" : "近 \(dates.count) 天\(what)：" + summary.joined(separator: "，") + latest)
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
        if mode == .total {
            return [allTotals].compactMap { totalEndLabel($0) }.map { $0.size().width }.max().map { $0 + 14 } ?? 8
        }
        let widths = zip(series, gains).compactMap { item, gain -> CGFloat? in
            guard let last = gain.last(where: { $0 != nil }) ?? nil else { return nil }
            return endLabel(item.platform, last, total: Self.latest(item), faded: false).size().width
        }
        return (widths.max() ?? 0) + 14
    }

    /// Where the lines go and the values they span. Measuring every end label and scanning every value is not free,
    /// and each point drawn asks for both: worked out once per data, size, mode and highlighted platform, so moving
    /// the pointer across the chart only redraws.
    private struct GeometryKey: Equatable {
        let bounds: NSRect, mode: Mode, highlighted: String?, data: Int
    }
    private var dataGeneration = 0
    private typealias Geometry = (plot: NSRect, range: (low: Int, high: Int), hasLines: Bool, bars: FollowerDailyBars)
    private var allDeltas: [Int?] = []
    private var reservesBarStrip = false
    private var geometry: (key: GeometryKey, value: Geometry)?

    private var cachedGeometry: Geometry {
        let key = GeometryKey(bounds: bounds, mode: mode, highlighted: highlightedPlatform, data: dataGeneration)
        if let geometry, geometry.key == key { return geometry.value }
        let fresh: Geometry = (computedPlot, computedRange, computedHasLines,
                               .make(series: series, picked: highlightedPlatform, lineDeltas: mode == .total && highlightedPlatform == nil ? allDeltas : nil, days: dates.count))
        geometry = (key, fresh)
        return fresh
    }

    private var plot: NSRect { cachedGeometry.plot }
    private var range: (low: Int, high: Int) { cachedGeometry.range }
    private var hasLines: Bool { cachedGeometry.hasLines }
    private var bars: FollowerDailyBars { cachedGeometry.bars }
    var barsForTest: FollowerDailyBars { bars }

    /// The strip under the plot where the daily bars stand, above the date labels.
    private var barRect: NSRect {
        let rest = bounds.divided(atDistance: 18, from: .maxYEdge).remainder
        return NSRect(x: plot.minX, y: rest.maxY - Self.barStrip, width: plot.width, height: Self.barStrip)
    }

    private var computedPlot: NSRect {
        var rest = bounds.divided(atDistance: 18, from: .maxYEdge).remainder
        if reservesBarStrip { rest = rest.divided(atDistance: Self.barStrip, from: .maxYEdge).remainder }
        var rect = rest.insetBy(dx: 0, dy: 10)
        let lines = computedHasLines
        let left: CGFloat = mode == .total && lines ? 44 : 8   // 总量: room for the gridline values
        rect.origin.x += left
        rect.size.width -= left + (lines ? labelColumn : 8)
        return rect
    }

    private var computedHasLines: Bool {
        mode == .total ? totalLine.values.compactMap { $0 }.count >= 2 : gains.contains { $0.compactMap { $0 }.count >= 2 }
    }

    private var computedRange: (low: Int, high: Int) {
        let values = plotted.flatMap { $0.compactMap { $0 } }
        if mode == .total {
            // Fitted to the counts, with a little air; never a span so thin that one follower looks like a cliff.
            let low = values.min() ?? 0, high = values.max() ?? 1
            let spread = max(high - low, max(10, high / 50))
            let pad = max(1, spread / 8)
            return (max(0, low - pad), high + pad)
        }
        let low = min(0, values.min() ?? 0), high = max(1, values.max() ?? 1)
        let pad = max(1, (high - low) / 10)
        return (low - (low < 0 ? pad : 0), high + pad)
    }

    /// 总量: three round values inside the range, each a faint gridline labelled at the left (「3万」「4万」).
    private var gridValues: [Int] {
        let (low, high) = range
        let raw = Double(high - low) / 3
        let magnitude = pow(10, floor(log10(max(raw, 1))))
        let step = [1.0, 2, 2.5, 5, 10].map { $0 * magnitude }.first { $0 >= raw } ?? raw
        var values: [Int] = []
        var value = (Double(low) / step).rounded(.up) * step
        while value <= Double(high) {
            values.append(Int(value))
            value += step
        }
        return values
    }

    /// The bottom the fill under a line runs to: the 0 line for 增量, the plot's floor for 总量.
    private var fillFloor: CGFloat { mode == .gain ? y(0) : plot.maxY }

    private func x(_ index: Int) -> CGFloat {
        dates.count < 2 ? plot.midX : plot.minX + plot.width * CGFloat(index) / CGFloat(dates.count - 1)
    }

    private func y(_ value: Int) -> CGFloat {
        let (low, high) = range
        return plot.maxY - plot.height * CGFloat(value - low) / CGFloat(max(1, high - low))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let zero = mode == .gain ? y(0) : plot.midY
        if mode == .gain {
            let baseline = NSBezierPath()
            baseline.move(to: NSPoint(x: plot.minX, y: zero))
            baseline.line(to: NSPoint(x: plot.maxX, y: zero))
            baseline.lineWidth = 1
            baseline.setLineDash([3, 3], count: 2, phase: 0)
            NSColor.separatorColor.setStroke()
            baseline.stroke()
        } else if hasLines {
            drawGrid()
        }
        drawAxisLabels()
        drawBars()

        guard hasLines else {
            Self.text("再记录一天，就能画出每个平台涨了多少", size: 12, color: .tertiaryLabelColor)
                .draw(at: NSPoint(x: plot.minX, y: zero - 22))
            return
        }
        if mode == .total {
            let line = totalLine
            drawLine(line.values, color: line.color)
            drawDots()
            if let label = totalEndLabel(line.values, name: line.name, color: line.color), let last = line.values.last(where: { $0 != nil }) ?? nil {
                label.draw(at: NSPoint(x: plot.maxX + 10, y: min(plot.maxY - 15, y(last) - 7)))
            }
            drawLateStartNote()
            if let hoverIndex { drawHover(hoverIndex) }
            return
        }
        // The highlighted platform last, on top; the rest fade while one is picked.
        let order = series.indices.sorted { (series[$0].platform == highlightedPlatform ? 1 : 0) < (series[$1].platform == highlightedPlatform ? 1 : 0) }
        for index in order {
            let faded = highlightedPlatform != nil && series[index].platform != highlightedPlatform
            drawLine(plotted[index], color: PanelUI.platformColor(series[index].platform).withAlphaComponent(faded ? 0.22 : 1))
        }
        drawDots()
        drawEndLabels()
        if let hoverIndex { drawHover(hoverIndex) }
    }

    /// 全平台 is a sum only on days every platform has a count, so it can start well inside the range: say why the
    /// left is empty (「10月21日前小红书没有数据」) instead of leaving a line that looks like two days of history.
    var lateStartNote: String? {
        guard mode == .total, highlightedPlatform == nil,
              let first = allTotals.firstIndex(where: { $0 != nil }), first > 0, dates.indices.contains(first) else { return nil }
        let missing = series.indices.filter { totals[$0].prefix(first).contains { $0 == nil } }
        guard !missing.isEmpty else { return nil }
        // A platform is named only when it has nothing at all before that day; one with a gap of a few days had
        // data, so 「没有数据」 would be wrong about it.
        guard missing.allSatisfy({ totals[$0].prefix(first).allSatisfy { $0 == nil } }) else {
            return "\(Self.shortDay(dates[first]))前有平台缺数据，全平台从这天画起"
        }
        let missingNames = missing.map { PanelUI.displayPlatformName(series[$0].platform) }
        let names = missingNames.count > 3 ? missingNames.prefix(3).joined(separator: "、") + "等" : missingNames.joined(separator: "、")
        return "\(Self.shortDay(dates[first]))前\(names)没有数据，全平台从这天画起"
    }

    private func drawLateStartNote() {
        guard let note = lateStartNote, let first = allTotals.firstIndex(where: { $0 != nil }) else { return }
        let text = Self.text(note, size: 11, color: .tertiaryLabelColor)
        let room = x(first) - plot.minX - 16
        guard room > 0 else { return }
        if text.size().width <= room {
            text.draw(at: NSPoint(x: plot.minX + (room - text.size().width) / 2, y: plot.midY - 7))
        } else {
            text.draw(with: NSRect(x: plot.minX, y: plot.midY - 16, width: room, height: 34), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    /// One bar per day, as tall as that day's change against the range's biggest; gains and losses in the colours
    /// chosen in 设置. While a day is hovered, the other bars step back.
    private func drawBars() {
        let (deltas, biggest) = (bars.values, bars.biggest)
        guard reservesBarStrip, biggest > 0 else { return }
        let strip = barRect
        let spacing = dates.count > 1 ? plot.width / CGFloat(dates.count - 1) : plot.width
        let width = max(1, min(6, spacing * 0.7))
        let tallest = strip.height - 6
        let (gain, loss) = (FollowerTrendAppearance.deltaColor(1, defaults: defaults), FollowerTrendAppearance.deltaColor(-1, defaults: defaults))
        for (index, delta) in deltas.enumerated() {
            guard let delta, delta != 0 else { continue }
            // A change too small to see at this scale stays a faint 1 pt tick, not a row of dashes.
            let scaled = tallest * CGFloat(delta.magnitude) / CGFloat(biggest), height = max(1, scaled)
            let bar = NSRect(x: x(index) - width / 2, y: strip.maxY - 2 - height, width: width, height: height)
            let dimmed = hoverIndex != nil && hoverIndex != index
            (delta > 0 ? gain : loss).withAlphaComponent((dimmed ? 0.35 : 0.85) * (scaled < 1 ? 0.45 : 1)).setFill()
            NSBezierPath(roundedRect: bar, xRadius: min(1.5, width / 2), yRadius: min(1.5, width / 2)).fill()
        }
    }

    private func drawGrid() {
        for value in gridValues {
            let level = y(value)
            SketchStyle.drawDashedLine(from: NSPoint(x: plot.minX, y: level), to: NSPoint(x: plot.maxX, y: level),
                                       color: SketchStyle.inkFaint, lineWidth: 0.8, dash: [4, 4])
            let label = Self.text(Self.count(value, step: gridValues.count > 1 ? gridValues[1] - gridValues[0] : nil), size: 10,
                                  color: .tertiaryLabelColor)
            label.draw(at: NSPoint(x: plot.minX - 8 - label.size().width, y: level - 7))
        }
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

    /// 总量's end label: 「● 全平台 17.34万 +1,991」 — the count now and how it moved across the range.
    private func totalEndLabel(_ values: [Int?], name: String = "全平台", color: NSColor = PanelUI.allPlatformsColor) -> NSAttributedString? {
        guard let first = values.first(where: { $0 != nil }) ?? nil, let last = values.last(where: { $0 != nil }) ?? nil else { return nil }
        let text = NSMutableAttributedString(attributedString: Self.text("● ", size: 8, color: color))
        text.append(Self.text(name + " ", size: 11, color: .secondaryLabelColor))
        text.append(Self.text(Self.count(last) + " ", size: 11, color: .labelColor, weight: .semibold))
        text.append(Self.text(Self.signed(last - first), size: 11, color: .secondaryLabelColor))
        return text
    }

    /// 「● 小红书 5.1万 +640」 at each line's end, nudged apart so close lines don't overprint.
    private func drawEndLabels() {
        var labels: [(y: CGFloat, text: NSAttributedString)] = []
        for (index, item) in series.enumerated() {
            guard let last = gains[index].last(where: { $0 != nil }) ?? nil,
                  let level = plotted[index].last(where: { $0 != nil }) ?? nil else { continue }
            let faded = highlightedPlatform != nil && item.platform != highlightedPlatform
            labels.append((y(level) - 7, endLabel(item.platform, last, total: Self.latest(item), faded: faded)))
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
                area.move(to: NSPoint(x: point.x, y: fillFloor))
                area.line(to: point)
                segmentStart = point
            } else {
                path.line(to: point)
                area.line(to: point)
            }
            if index == values.count - 1 || values[index + 1] == nil {
                area.line(to: NSPoint(x: point.x, y: fillFloor))
                area.close()
                if mode == .total { SketchStyle.fillHatch(area, spacing: 6, color: color.withAlphaComponent(0.12), lineWidth: 0.9) }
                else { color.withAlphaComponent(0.03).setFill(); area.fill() }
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
        if mode == .total {
            // On the one line: every platform's videos for 全平台, only the hovered platform's for its own line.
            let line = totalLine.values
            return dots.compactMap { dot in
                guard highlightedPlatform == nil || dot.platform == highlightedPlatform,
                      let dayIndex = dates.firstIndex(of: dot.day),
                      let value = line[dayIndex] ?? line[..<dayIndex].last(where: { $0 != nil }) ?? nil else { return nil }
                return (dot, NSRect(x: x(dayIndex) - 4, y: y(value) - 4, width: 8, height: 8))
            }
        }
        return dots.compactMap { dot in
            guard let seriesIndex = series.firstIndex(where: { $0.platform == dot.platform }),
                  let dayIndex = dates.firstIndex(of: dot.day),
                  let value = plotted[seriesIndex][dayIndex] ?? plotted[seriesIndex][..<dayIndex].last(where: { $0 != nil }) ?? nil else { return nil }
            return (dot, NSRect(x: x(dayIndex) - 4, y: y(value) - 4, width: 8, height: 8))
        }
    }

    private func drawDots() {
        for (dot, rect) in dotRects() {
            let ring = NSBezierPath(ovalIn: rect)
            ThemeTokens.cardSurface.setFill()
            ring.fill()
            ring.lineWidth = 1.5
            let faded = mode == .gain && highlightedPlatform != nil && dot.platform != highlightedPlatform
            PanelUI.platformColor(dot.platform).withAlphaComponent(faded ? 0.25 : 1).setStroke()
            ring.stroke()
        }
    }

    private func drawHover(_ index: Int) {
        let guide = NSBezierPath()
        guide.move(to: NSPoint(x: x(index), y: plot.minY))
        guide.line(to: NSPoint(x: x(index), y: reservesBarStrip ? barRect.maxY - 2 : plot.maxY))
        guide.lineWidth = 1
        NSColor.tertiaryLabelColor.setStroke()
        guide.stroke()

        let day = NSMutableAttributedString(attributedString: Self.text(Self.shortDay(dates[index]), size: 11, color: .secondaryLabelColor))
        if bars.values.indices.contains(index), let change = bars.values[index] {
            let whose = highlightedPlatform.map { PanelUI.displayPlatformName($0) + " " } ?? ""
            day.append(Self.text("  \(whose)当天 ", size: 11, color: .secondaryLabelColor))
            day.append(Self.text(Self.signed(change), size: 11, color: change == 0 ? .secondaryLabelColor
                                 : FollowerTrendAppearance.deltaColor(change, defaults: defaults), weight: .semibold))
            let absent = bars.missing[index].map(PanelUI.displayPlatformName)
            if !absent.isEmpty { day.append(Self.text(" · \(absent.joined(separator: "、"))这天没记录", size: 11, color: .tertiaryLabelColor)) }
        }
        var lines: [NSAttributedString] = [day]
        if mode == .total, highlightedPlatform == nil, let total = allTotals[index] {
            let line = NSMutableAttributedString(attributedString: Self.text("● ", size: 9, color: PanelUI.allPlatformsColor))
            line.append(Self.text("全平台  \(PanelUI.formatMetricNumber(total))", size: 12, color: .labelColor, weight: .semibold))
            lines.append(line)
        }
        for (seriesIndex, item) in series.enumerated() where mode == .gain || highlightedPlatform == nil || item.platform == highlightedPlatform {
            guard let value = gains[seriesIndex][index] else { continue }
            let line = NSMutableAttributedString(attributedString: Self.text("● ", size: 9, color: PanelUI.platformColor(item.platform)))
            // 总量 leads with the count that day; the gain since the range began follows either way.
            let total = mode == .total ? totals[seriesIndex][index].map { PanelUI.formatMetricNumber($0) + "  " } ?? "" : ""
            if mode == .total, totals[seriesIndex][index] == nil { continue }
            line.append(Self.text("\(PanelUI.displayPlatformName(item.platform))  \(total)\(Self.signed(value))", size: 12, color: .labelColor))
            lines.append(line)
        }
        let titles = dots.filter { $0.day == dates[index] }.map(\.title)
        for title in titles.prefix(titles.count > 4 ? 3 : 4) { lines.append(Self.text("▶ " + Self.clip(title, 18), size: 11, color: .secondaryLabelColor)) }
        if titles.count > 4 { lines.append(Self.text("等 \(titles.count) 条", size: 11, color: .tertiaryLabelColor)) }
        let width = (lines.map { $0.size().width }.max() ?? 0) + 20
        let height = CGFloat(lines.count) * 17 + 12
        var box = NSRect(x: x(index) + 10, y: plot.minY, width: width, height: height)
        if box.maxX > bounds.maxX { box.origin.x = max(bounds.minX, x(index) - 10 - width) }
        let background = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
        SketchStyle.cardPaper.setFill()
        background.fill()
        SketchStyle.inkStrongBorder.setStroke()
        background.lineWidth = 1.0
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
        guard dates.count > 1, plot.width > 0 else { return }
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
    var gridValuesForTest: [Int] { mode == .total && hasLines ? gridValues : [] }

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

    /// A count the way 今天's total reads it: 「17.34万」 from 10,000 up (more decimals when gridlines are closer than
    /// 100), plain digits below.
    static func count(_ value: Int, step: Int? = nil) -> String {
        guard value >= 10_000 else { return PanelUI.formatMetricNumber(value) }
        let decimals = step.map { $0 % 1_000 == 0 ? 1 : $0 % 100 == 0 ? 2 : 3 } ?? 2
        return String(format: "%.\(decimals)f万", Double(value) / 10_000)
    }

    private static func clip(_ text: String, _ limit: Int) -> String { text.count > limit ? String(text.prefix(limit)) + "…" : text }
}
