import AppKit

enum FollowerTrendAppearance {
    static let gainsAreGreenKey = "FollowerTrendGainsAreGreen"
    static let didChangeNotification = Notification.Name("FollowerTrendAppearanceDidChange")

    static func gainsAreGreen(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: gainsAreGreenKey)
    }

    static func setGainsAreGreen(_ gainsAreGreen: Bool, in defaults: UserDefaults = .standard) {
        guard gainsAreGreen != Self.gainsAreGreen(in: defaults) else { return }
        defaults.set(gainsAreGreen, forKey: gainsAreGreenKey)
        NotificationCenter.default.post(name: didChangeNotification, object: defaults)
    }

    static func deltaColor(_ delta: Int, defaults: UserDefaults = .standard) -> NSColor {
        guard delta != 0 else { return .secondaryLabelColor }
        let green = (delta > 0) == gainsAreGreen(in: defaults)
        return green ? .systemGreen : .systemRed
    }
}

final class FollowerTrendView: NSView {
    let points: [FollowerTrendPoint]
    let dailyDeltas: [Int?]

    private let defaults: UserDefaults
    private let compact: Bool
    private let usesOwnFocus: Bool
    private let minimumFollowers: Int?
    private let maximumFollowers: Int?
    private let maximumDelta: UInt
    private var hoverIndex: Int?
    private var keyboardIndex: Int?
    private var chartTrackingArea: NSTrackingArea?

    var selectedIndex: Int? { hoverIndex ?? keyboardIndex }
    /// Line and area colour; overview cards pass the platform colour so each platform reads at a glance.
    var tint: NSColor = .labelColor { didSet { needsDisplay = true } }
    /// 发布日标注 (from maitian): a dashed line on each day something went out, so a jump can be read against the post behind it.
    var markers: [PublishMarker] = [] {
        didSet {
            guard markers != oldValue else { return }
            markerIndexes = Dictionary(grouping: markers, by: \.day).reduce(into: [:]) { result, entry in
                if let index = points.firstIndex(where: { $0.date == entry.key }) { result[index] = entry.value }
            }
            needsDisplay = true
        }
    }
    private(set) var markerIndexes: [Int: [PublishMarker]] = [:]

    init(points: [FollowerTrendPoint], dailyDeltas: [Int?], defaults: UserDefaults = .standard,
         compact: Bool = false, usesOwnFocus: Bool = true) {
        self.points = points
        self.dailyDeltas = dailyDeltas
        self.defaults = defaults
        self.compact = compact
        self.usesOwnFocus = usesOwnFocus
        let counts = points.compactMap(\.followers)
        minimumFollowers = counts.min()
        maximumFollowers = counts.max()
        maximumDelta = dailyDeltas.compactMap { $0?.magnitude }.max() ?? 0
        super.init(frame: .zero)
        focusRingType = usesOwnFocus ? .exterior : .none
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("粉丝走势")
        setAccessibilityHelp("用左右方向键查看每日数据")
        updateAccessibilityValue()
        NotificationCenter.default.addObserver(self, selector: #selector(appearanceDidChange),
                                               name: FollowerTrendAppearance.didChangeNotification, object: defaults)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { usesOwnFocus }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: compact ? 52 : 72)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
    }

    override func resignFirstResponder() -> Bool {
        setCardFocused(false)
        return super.resignFirstResponder()
    }

    func setCardFocused(_ focused: Bool) {
        if !focused, keyboardIndex != nil {
            keyboardIndex = nil
            selectionDidChange()
        }
    }

    func moveSelection(by offset: Int) {
        guard !points.isEmpty else { return }
        let startingIndex = selectedIndex ?? points.count - 1
        keyboardIndex = max(0, min(points.count - 1, startingIndex + offset))
        hoverIndex = nil
        selectionDidChange()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: moveSelection(by: -1)
        case 124: moveSelection(by: 1)
        default: super.keyDown(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let chartTrackingArea { removeTrackingArea(chartTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        chartTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { selectLocation(from: event) }

    override func mouseMoved(with event: NSEvent) { selectLocation(from: event) }

    override func mouseExited(with event: NSEvent) {
        hoverIndex = nil
        selectionDidChange()
    }

    override func mouseDown(with event: NSEvent) {
        guard usesOwnFocus else {
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        selectLocation(from: event)
    }

    private var plotLeft: CGFloat { bounds.minX + 3 }
    private var plotRight: CGFloat { max(plotLeft, bounds.maxX - 3) }
    private var plotTop: CGFloat { bounds.minY + 3 }
    /// The line takes the top three quarters, the daily bars the rest — at any height the card gives it (72 → 54,
    /// 52 → 39), so a squeezed chart still has room for its bars instead of flattening them to a dashed 1 pt strip.
    private var plotBottom: CGFloat { max(plotTop, bounds.minY + (bounds.height * 0.75).rounded() - 3) }
    private var volumeBottom: CGFloat { bounds.maxY - 1 }
    private var daySpacing: CGFloat { (plotRight - plotLeft) / CGFloat(max(1, points.count - 1)) }

    private func xPosition(_ index: Int) -> CGFloat {
        points.count == 1 ? bounds.midX : plotLeft + CGFloat(index) * daySpacing
    }

    private func selectLocation(from event: NSEvent) {
        guard !points.isEmpty, daySpacing > 0 else { return }
        let x = convert(event.locationInWindow, from: nil).x
        let next = max(0, min(points.count - 1, Int(((x - plotLeft) / daySpacing).rounded())))
        guard next != hoverIndex else { return }
        hoverIndex = next
        selectionDidChange()
    }

    @objc private func appearanceDidChange(_ notification: Notification) { needsDisplay = true }

    private func selectionDidChange() {
        updateAccessibilityValue()
        needsDisplay = true
    }

    private func updateAccessibilityValue() {
        let label = selectedIndex.map(tooltipText)
            ?? (minimumFollowers == nil ? "还没有可绘制的数据" : "\(points.count) 天")
        setAccessibilityValue(label)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !bounds.isEmpty else { return }
        if let minimumFollowers, let maximumFollowers {
            SketchStyle.drawDashedLine(from: NSPoint(x: plotLeft, y: plotBottom + 0.5),
                                       to: NSPoint(x: plotRight, y: plotBottom + 0.5),
                                       color: SketchStyle.inkFaint, lineWidth: 0.75, dash: [2.5, 2.5])
            drawFollowerLine(minimum: minimumFollowers, maximum: maximumFollowers)
        } else {
            let placeholder = line(from: NSPoint(x: plotLeft, y: (plotTop + plotBottom) / 2),
                                   to: NSPoint(x: plotRight, y: (plotTop + plotBottom) / 2))
            placeholder.setLineDash([3, 3], count: 2, phase: 0)
            NSColor.tertiaryLabelColor.setStroke()
            placeholder.stroke()
        }
        drawPublishMarkers()
        drawDailyBars()
        if let selectedIndex {
            drawCrosshair(at: selectedIndex)
            drawTooltip(at: selectedIndex)
        }
    }

    private func yPosition(_ followers: Int, minimum: Int, maximum: Int) -> CGFloat {
        let spread = CGFloat(maximum) - CGFloat(minimum)
        guard spread > 0 else { return (plotTop + plotBottom) / 2 }
        let fraction = (CGFloat(followers) - CGFloat(minimum)) / spread
        return plotBottom - (plotBottom - plotTop) * fraction
    }

    private func drawFollowerLine(minimum: Int, maximum: Int) {
        var run: [NSPoint] = []
        for (index, point) in points.enumerated() {
            if let followers = point.followers {
                let y = yPosition(followers, minimum: minimum, maximum: maximum)
                run.append(NSPoint(x: xPosition(index), y: y))
            } else {
                drawLineRun(run)
                run.removeAll(keepingCapacity: true)
            }
        }
        drawLineRun(run)
    }

    private func drawLineRun(_ samples: [NSPoint]) {
        guard let first = samples.first, let last = samples.last else { return }
        let strokeColor = tint.withAlphaComponent(0.92)
        if samples.count == 1 {
            strokeColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: first.x - 1.5, y: first.y - 1.5, width: 3, height: 3)).fill()
            return
        }
        let curve = NSBezierPath()
        curve.lineWidth = compact ? 1.65 : 1.9
        curve.lineCapStyle = .round
        curve.lineJoinStyle = .round
        curve.move(to: first)
        for sample in samples.dropFirst() { curve.line(to: sample) }

        let area = NSBezierPath()
        area.append(curve)
        area.line(to: NSPoint(x: last.x, y: plotBottom))
        area.line(to: NSPoint(x: first.x, y: plotBottom))
        area.close()
        SketchStyle.fillHatch(area, spacing: compact ? 5 : 6, color: SketchStyle.hatchStroke, lineWidth: compact ? 0.65 : 0.8)
        strokeColor.setStroke()
        curve.stroke()

        let dotR: CGFloat = compact ? 2.1 : 2.5
        let endDot = NSBezierPath(ovalIn: NSRect(x: last.x - dotR, y: last.y - dotR, width: dotR * 2, height: dotR * 2))
        SketchStyle.cardPaper.setFill()
        endDot.fill()
        strokeColor.setStroke()
        endDot.lineWidth = compact ? 1.3 : 1.5
        endDot.stroke()
    }

    private func drawDailyBars() {
        guard maximumDelta > 0 else { return }
        // Dense time ranges keep distinct daily bars at narrow card widths.
        let width = min(5, daySpacing * 0.8)
        let radius = min(1, width / 2)
        let maximumHeight = max(1, volumeBottom - plotBottom - 4)
        let gainColor = FollowerTrendAppearance.deltaColor(1, defaults: defaults)
        let lossColor = FollowerTrendAppearance.deltaColor(-1, defaults: defaults)
        for index in points.indices {
            guard let delta = delta(at: index), delta != 0 else { continue }
            let height = max(1, maximumHeight * CGFloat(delta.magnitude) / CGFloat(maximumDelta))
            let bar = NSRect(x: xPosition(index) - width / 2, y: volumeBottom - height, width: width, height: height)
            (delta > 0 ? gainColor : lossColor).setFill()
            NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
        }
    }

    /// Dashed hairline from the top of the plot to the bars, with the brand seed on top. Drawn under the bars and line
    /// so the data stays in front; omitted in the menu-bar sparkline (30 pt) where there is no room to read it.
    private func drawPublishMarkers() {
        guard bounds.height >= 44, !markerIndexes.isEmpty else { return }
        for index in markerIndexes.keys.sorted() {
            let x = xPosition(index).rounded(.down) + 0.5
            let rule = line(from: NSPoint(x: x, y: plotTop + 4), to: NSPoint(x: x, y: volumeBottom))
            rule.setLineDash([2, 2], count: 2, phase: 0)
            NSColor.tertiaryLabelColor.setStroke()
            rule.stroke()
            SketchStyle.ink.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: NSRect(x: x - 2.5, y: plotTop - 1, width: 5, height: 5)).fill()
        }
    }

    private func drawCrosshair(at index: Int) {
        let x = xPosition(index)
        NSColor.tertiaryLabelColor.setStroke()
        line(from: NSPoint(x: x, y: plotTop), to: NSPoint(x: x, y: volumeBottom)).stroke()
        guard let followers = points[index].followers, let minimumFollowers, let maximumFollowers else { return }
        let y = yPosition(followers, minimum: minimumFollowers, maximum: maximumFollowers)
        line(from: NSPoint(x: plotLeft, y: y), to: NSPoint(x: plotRight, y: y)).stroke()
        NSColor.labelColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 2, y: y - 2, width: 4, height: 4)).fill()
    }

    private func line(from start: NSPoint, to end: NSPoint) -> NSBezierPath {
        let shape = NSBezierPath()
        shape.lineWidth = 0.5
        shape.move(to: start)
        shape.line(to: end)
        return shape
    }

    private func delta(at index: Int) -> Int? {
        dailyDeltas.indices.contains(index) ? dailyDeltas[index] : nil
    }

    private func tooltipText(for index: Int) -> String {
        let base = dataText(for: index)
        guard let published = markerIndexes[index], !published.isEmpty else { return base }
        let titles = published.prefix(2).map { "「\($0.title)」" }.joined(separator: "")
        return base + " · 发布" + titles + (published.count > 2 ? " 等 \(published.count) 条" : "")
    }

    func tooltipTextForTest(_ index: Int) -> String { tooltipText(for: index) }

    private func dataText(for index: Int) -> String {
        let point = points[index]
        let parts = point.date.split(separator: "-")
        let date = parts.count == 3 ? "\(Int(parts[1]) ?? 0)月\(Int(parts[2]) ?? 0)日" : point.date
        if let followers = point.followers {
            var text = "\(date) · \(ChineseNumberParser.format(followers))"
            if let delta = delta(at: index) { text += " · \(delta > 0 ? "+" : "")\(ChineseNumberParser.format(delta))" }
            return text
        }
        let names = point.missingAccountNames.joined(separator: "、")
        return names.isEmpty ? "\(date) · 还没有数据" : "\(date) · \(names) 当天无数据"
    }

    private func drawTooltip(at index: Int) {
        let maximumWidth = min(220, bounds.width - 6)
        guard maximumWidth > 12 else { return }
        let text = NSAttributedString(string: tooltipText(for: index), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.labelColor
        ])
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        let width = min(ceil(text.size().width) + 12, maximumWidth)
        let measuredHeight = text.boundingRect(with: NSSize(width: width - 12, height: 36), options: options).height
        let height = min(ceil(measuredHeight) + 8, bounds.height - 6)
        guard height > 8 else { return }
        let x = xPosition(index)
        let preferredOrigin = x + 6 + width < bounds.maxX ? x + 6 : x - 6 - width
        let origin = max(bounds.minX + 3, min(preferredOrigin, bounds.maxX - width - 3))
        let box = NSRect(x: origin, y: bounds.minY + 3, width: width, height: height)
        SketchStyle.cardPaper.setFill()
        let shape = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        shape.fill()
        SketchStyle.inkStrongBorder.setStroke()
        shape.lineWidth = 0.9
        shape.stroke()
        text.draw(with: box.insetBy(dx: 6, dy: 4), options: options, context: nil)
    }
}
