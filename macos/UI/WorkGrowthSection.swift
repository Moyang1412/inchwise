import AppKit

/// 复盘 › 增长曲线: how this video's plays (赞 where plays are private) grew since it went up, and the account's other
/// videos at the same age — so a two-day-old video isn't judged against old videos' lifetime totals.
extension WorkReviewView {
    func renderGrowth(for work: PublishedWork) {
        growthHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        growthChartForTest = nil
        let content = makeGrowthSection(for: work)
        growthHost.isHidden = content == nil
        guard let content else { return }
        growthHost.addArrangedSubview(content)
        content.widthAnchor.constraint(equalTo: growthHost.widthAnchor).isActive = true
    }

    private func makeGrowthSection(for work: PublishedWork, now: Date = Date()) -> NSView? {
        let basis = work.reviewBasis.label
        let metric = basis == "播放" ? "views" : "likes"
        let works = store.allPublishedWorks()
        let curves = store.workGrowthCurves(accountID: work.accountID, metric: metric, works: works)
        let title = NSTextField(labelWithString: "增长曲线")
        title.font = ThemeTokens.Typography.listTitle
        var rows: [NSView] = []

        guard let curve = curves[work.id], curve.sampleCount > 0 else {
            // Old videos have stopped growing and are never sampled; a young one will be from the next refresh.
            guard let published = work.publishedAt, now.timeIntervalSince(published) <= WorkGrowthHistory.window else { return nil }
            rows = [title, Self.growthNote("每次刷新作品都会记下这条的\(basis)数，每天自动刷新一次，过两天这里就能看到它怎么涨。")]
            return Self.growthStack(rows)
        }
        let peers = curves.filter { $0.key != work.id }.map(\.value)
        let comparison = WorkGrowthComparison.make(for: curve, peers: peers)
        let ageText = WorkGrowthComparison.ageText(curve.age)
        let own = PanelUI.formatMetricNumber(Int(curve.latest.rounded()), compact: true)
        let summary: NSAttributedString
        if let median = comparison.medianNow {
            let versus = WorkComparison.versus(curve.latest, median)
            let tone: NSColor = versus.tone > 0 ? .systemGreen : versus.tone < 0 ? .systemOrange : .secondaryLabelColor
            let text = NSMutableAttributedString(
                string: "\(ageText)：\(basis) \(own)，\(comparison.peersNow) 条作品同龄时平常 \(PanelUI.formatMetricNumber(Int(median.rounded()), compact: true))，",
                attributes: [.font: ThemeTokens.Typography.secondary, .foregroundColor: NSColor.secondaryLabelColor])
            text.append(NSAttributedString(string: versus.text == "持平" ? "持平" : "\(versus.text)",
                                           attributes: [.font: ThemeTokens.Typography.secondary, .foregroundColor: tone]))
            summary = text
        } else {
            let since = store.workGrowthStartedAt.map { "（从 \(PublishedWorkFormat.day($0)) 开始记录）" } ?? ""
            summary = NSAttributedString(
                string: "\(ageText)：\(basis) \(own)。同龄的作品还不到 \(WorkComparison.minimumPeers) 条有记录\(since)，攒够了就能比同龄平常。",
                attributes: [.font: ThemeTokens.Typography.secondary, .foregroundColor: NSColor.secondaryLabelColor])
        }
        let line = SelfSizingWrapLabel(wrappingLabelWithString: "")
        line.attributedStringValue = summary
        line.maximumNumberOfLines = 2
        line.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let legend = PanelUI.makeInlineCaption(comparison.medianCurve.isEmpty ? "" : "实线 这一条 · 虚线 同龄平常", size: 11)
        legend.textColor = .tertiaryLabelColor
        let header = NSStackView(views: [title, NSView(), legend])
        header.alignment = .firstBaseline
        rows = [header, line]
        if curve.points.count >= 2 {
            let chart = WorkGrowthChartView(comparison: comparison, basis: basis)
            growthChartForTest = chart
            rows += [chart, chart.caption]
        }
        return Self.growthStack(rows)
    }

    private static func growthNote(_ text: String) -> NSTextField {
        let note = SelfSizingWrapLabel(wrappingLabelWithString: text)
        note.font = ThemeTokens.Typography.secondary
        note.textColor = .secondaryLabelColor
        note.maximumNumberOfLines = 2
        note.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        return note
    }

    private static func growthStack(_ rows: [NSView]) -> NSView {
        let stack = NSStackView(views: rows)
        stack.identifier = NSUserInterfaceItemIdentifier("work-review.growth")
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        for row in rows { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }
}

/// The curve itself: this video's count by hours/days since it went up (solid, its samples as dots), and the median of
/// the account's other videos at each age (dashed). Hover to read a sample.
final class WorkGrowthChartView: NSView {
    let caption = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .defaultLow)
    let comparison: WorkGrowthComparison
    private let basis: String
    private let maxAge: TimeInterval
    private let maxValue: Double
    private var hovered: WorkGrowthCurve.Point? { didSet { if hovered != oldValue { needsDisplay = true; updateCaption() } } }
    private var hasAnimatedIn = false
    private static let inset = NSEdgeInsets(top: 8, left: 44, bottom: 20, right: 10)

    init(comparison: WorkGrowthComparison, basis: String) {
        self.comparison = comparison
        self.basis = basis
        maxAge = max(comparison.curve.age, 3_600)
        let highest = (comparison.curve.points + comparison.medianCurve).map(\.value).max() ?? 1
        maxValue = Self.niceCeiling(max(highest, 1))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 132).isActive = true
        caption.textColor = .tertiaryLabelColor
        caption.lineBreakMode = .byTruncatingTail
        updateCaption()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("增长曲线：\(WorkGrowthComparison.ageText(comparison.curve.age))，\(basis) \(Int(comparison.curve.latest))")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 1, 2 or 5 times a power of ten at or above `value`, so the top line reads as a round number.
    static func niceCeiling(_ value: Double) -> Double {
        let power = pow(10, floor(log10(value)))
        for step in [1.0, 2, 5, 10] where step * power >= value { return step * power }
        return 10 * power
    }

    private var plot: NSRect {
        let i = Self.inset
        return NSRect(x: i.left, y: i.bottom, width: max(bounds.width - i.left - i.right, 1), height: max(bounds.height - i.top - i.bottom, 1))
    }

    func location(of point: WorkGrowthCurve.Point) -> NSPoint {
        let p = plot
        return NSPoint(x: p.minX + CGFloat(point.age / maxAge) * p.width, y: p.minY + CGFloat(point.value / maxValue) * p.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = plot
        let labelAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                                               .foregroundColor: NSColor.tertiaryLabelColor]
        // Three gridlines: 0 (solid ink baseline), half & top (dashed sketchbook rules), labelled on the left.
        for fraction in [0.0, 0.5, 1.0] {
            let y = p.minY + CGFloat(fraction) * p.height
            if fraction == 0 {
                SketchStyle.inkBorder.setFill()
                NSRect(x: p.minX, y: y - 0.5, width: p.width, height: 1).fill()
            } else {
                SketchStyle.drawDashedLine(from: NSPoint(x: p.minX, y: y), to: NSPoint(x: p.maxX, y: y),
                                           color: SketchStyle.inkFaint, lineWidth: 0.8, dash: [4, 4])
            }
            let text = NSAttributedString(string: PanelUI.formatMetricNumber(Int(maxValue * fraction), compact: true), attributes: labelAttributes)
            let size = text.size()
            text.draw(at: NSPoint(x: p.minX - size.width - 6, y: y - size.height / 2))
        }
        // Ages along the bottom: 发布, then whole days (or hours for a video under two days old).
        var lastRight = -CGFloat.infinity
        for age in Self.ageTicks(maxAge) {
            let label = age == 0 ? "发布" : maxAge >= 2 * 86_400 ? "\(Int((age / 86_400).rounded()))天" : Self.shortAge(age)
            let text = NSAttributedString(string: label, attributes: labelAttributes)
            let size = text.size()
            let x = p.minX + CGFloat(age / maxAge) * p.width
            let left = min(max(x - (age == 0 ? 0 : size.width / 2), p.minX), p.maxX - size.width)
            guard left >= lastRight + 8 else { continue }
            text.draw(at: NSPoint(x: left, y: p.minY - size.height - 4))
            lastRight = left + size.width
            if age > 0 {
                NSColor.labelColor.withAlphaComponent(0.16).setFill()
                NSRect(x: x - 0.5, y: p.minY - 3, width: 1, height: 3).fill()
            }
        }

        if comparison.medianCurve.count >= 2 {
            let median = NSBezierPath()
            for (index, point) in comparison.medianCurve.enumerated() {
                index == 0 ? median.move(to: location(of: point)) : median.line(to: location(of: point))
            }
            median.lineWidth = 1.5
            median.setLineDash([4, 3], count: 2, phase: 0)
            NSColor.secondaryLabelColor.withAlphaComponent(0.8).setStroke()
            median.stroke()
        }

        let own = NSBezierPath()
        for (index, point) in comparison.curve.points.enumerated() {
            index == 0 ? own.move(to: location(of: point)) : own.line(to: location(of: point))
        }
        own.lineWidth = 2
        own.lineJoinStyle = .round
        SketchStyle.ink.setStroke()
        own.stroke()
        let samples = comparison.curve.points.filter { $0.age > 0 || $0.value > 0 }
        for point in samples {
            let c = location(of: point)
            let r: CGFloat = point == hovered ? 4.5 : point == samples.last ? 3.5 : 2.8
            let dot = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            (point == samples.last ? SketchStyle.ink : SketchStyle.cardPaper).setFill()
            dot.fill()
            dot.lineWidth = 1.5
            SketchStyle.ink.setStroke()
            dot.stroke()
        }
    }

    /// 0, then round steps that give at most about five ticks: 6/12 hours under two days, else 1/2/5/7/10 days.
    static func ageTicks(_ maxAge: TimeInterval) -> [TimeInterval] {
        let hour: TimeInterval = 3_600, day = 86_400.0
        let steps = maxAge < 2 * day ? [3 * hour, 6 * hour, 12 * hour] : [day, 2 * day, 5 * day, 7 * day, 10 * day]
        let step = steps.first { maxAge / $0 <= 5 } ?? steps[steps.count - 1]
        return stride(from: 0, through: maxAge + 1, by: step).map { $0 }
    }

    /// 「18小时」「3天」
    static func shortAge(_ age: TimeInterval) -> String {
        age < 48 * 3_600 ? "\(max(Int((age / 3_600).rounded()), 1))小时" : "\(Int((age / 86_400).rounded()))天"
    }

    private func updateCaption() {
        guard let point = hovered else {
            caption.stringValue = "每个点是一次取数（每天自动刷新一次）· 指一下看当时的\(basis)数"
            caption.textColor = .tertiaryLabelColor
            return
        }
        var text = "\(WorkGrowthComparison.ageText(point.age))时 \(basis) \(PanelUI.formatMetricNumber(Int(point.value.rounded())))"
        if let median = comparison.medianCurve.min(by: { abs($0.age - point.age) < abs($1.age - point.age) }),
           abs(median.age - point.age) <= maxAge / 24 + 1 {
            text += " · 同龄平常 \(PanelUI.formatMetricNumber(Int(median.value.rounded())))"
        }
        caption.stringValue = text
        caption.textColor = .secondaryLabelColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let at = convert(event.locationInWindow, from: nil)
        let samples = comparison.curve.points.filter { $0.age > 0 || $0.value > 0 }
        hovered = samples.min { abs(location(of: $0).x - at.x) < abs(location(of: $1).x - at.x) }
            .flatMap { abs(location(of: $0).x - at.x) <= 24 ? $0 : nil }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animateInIfReady()
    }

    override func layout() {
        super.layout()
        animateInIfReady()
    }

    private func animateInIfReady() {
        guard !hasAnimatedIn, window != nil, bounds.width > 0 else { return }
        hasAnimatedIn = true
        Motion.drawIn(self, duration: 0.44)
    }

    override func mouseExited(with event: NSEvent) { hovered = nil }
}
