import AppKit
import QuartzCore

/// The next round number the total is heading for — 「离 18 万还差 6,152 · 照近 7 天的速度约 22 天 · 已连续 9 天涨粉」 —
/// or, for a few days after one is passed, 「🎉 11月18日 跨过 17 万」. Round numbers step with size: hundreds under
/// a thousand, thousands under ten thousand, then every 万 up to a million.
struct FollowerMilestone: Equatable {
    let target: Int
    let previous: Int
    let remaining: Int
    let progress: Double
    /// Days to the target at the recent average daily gain; nil when followers aren't growing or it's over a year.
    let etaDays: Int?
    /// Days in a row (ending at the newest day with a count) that the total grew.
    let streak: Int
    /// The day the total passed `previous`, when that was in the last three days.
    let crossedOn: String?

    static func step(for count: Int) -> Int {
        switch count {
        case ..<1_000: return 100
        case ..<10_000: return 1_000
        case ..<1_000_000: return 10_000
        case ..<10_000_000: return 100_000
        default: return 1_000_000
        }
    }

    /// `points` and `dailyDeltas` are one per calendar day, oldest first, ending today (as `FollowerTrend` gives them):
    /// the window is counted in days, not in days that happen to have data.
    static func make(current: Int?, points: [FollowerTrendPoint], dailyDeltas: [Int?]) -> FollowerMilestone? {
        guard let current, current > 0 else { return nil }
        let step = step(for: current)
        let previous = current / step * step
        let target = previous + step
        // The last seven days' gains; days without data are left out of the average, not replaced by older days.
        let recent = dailyDeltas.suffix(7).compactMap { $0 }
        let average = recent.isEmpty ? 0 : Double(recent.reduce(0, +)) / Double(recent.count)
        let remaining = target - current
        var eta: Int?
        if average > 0 {
            let days = (Double(remaining) / average).rounded(.up)
            if days <= 365 { eta = max(Int(days), 1) }
        }
        return FollowerMilestone(target: target, previous: previous, remaining: remaining,
                                 progress: Double(current - previous) / Double(step), etaDays: eta,
                                 streak: streak(points: points, dailyDeltas: dailyDeltas),
                                 crossedOn: crossing(of: previous, in: points))
    }

    /// Days in a row the total grew, ending at the newest day with a count. A day not counted yet (today before the
    /// fetch) is skipped; a gap anywhere else ends the run, since nobody knows whether that day grew.
    static func streak(points: [FollowerTrendPoint], dailyDeltas: [Int?]) -> Int {
        var index = dailyDeltas.count - 1
        if points.count == dailyDeltas.count {
            while index >= 0, points[index].followers == nil { index -= 1 }
        } else {
            while index >= 0, dailyDeltas[index] == nil { index -= 1 }
        }
        var streak = 0
        while index >= 0, let delta = dailyDeltas[index], delta > 0 {
            streak += 1
            index -= 1
        }
        return streak
    }

    /// The day the total went from under `previous` to at or over it, among the last three days — only when the day
    /// before has a count too, so a gap doesn't get a crossing pinned on the day the data came back.
    static func crossing(of previous: Int, in points: [FollowerTrendPoint]) -> String? {
        guard previous > 0, points.count >= 2 else { return nil }
        for index in points.indices.dropFirst().suffix(3).reversed() {
            guard let now = points[index].followers, let before = points[index - 1].followers else { continue }
            if now >= previous && before < previous { return points[index].date }
        }
        return nil
    }

    /// 「18 万」「9,000」「120 万」.
    static func round(_ value: Int) -> String {
        guard value >= 10_000 else { return PanelUI.formatMetricNumber(value) }
        let wan = Double(value) / 10_000
        return (wan == wan.rounded() ? String(Int(wan)) : String(format: "%.1f", wan)) + " 万"
    }

    var text: String {
        var parts: [String]
        if let crossedOn {
            parts = ["🎉 \(FollowerMilestone.dayText(crossedOn)) 跨过 \(Self.round(previous))", "下一站 \(Self.round(target))"]
        } else {
            parts = ["离 \(Self.round(target)) 还差 \(PanelUI.formatMetricNumber(remaining))"]
            if let etaDays { parts.append(etaDays <= 1 ? "照这个速度明天就到" : "照近 7 天的速度约 \(etaDays) 天") }
        }
        if streak >= 3 { parts.append("已连续 \(streak) 天涨粉") }
        return parts.joined(separator: " · ")
    }

    static func dayText(_ day: String) -> String {
        if day == FollowerAPI.day() { return "今天" }
        let parts = day.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let date = Int(parts[2]) else { return day }
        return "\(month)月\(date)日"
    }
}

/// The milestone as a line: a flag, a short bar filled to the way from the last round number to the next, the
/// words. The bar fills in once (left to right, under a second) the first time a target is shown; then the flag
/// flutters, or for a target just crossed the popper goes off.
final class FollowerMilestoneView: NSStackView {
    let milestone: FollowerMilestone
    private let fill = ThemedLayerView()
    private var glyph = NSImageView()
    private var popper: DispatchSourceTimer?
    private static var revealed = Set<Int>()
    static let barWidth: CGFloat = 96

    init(_ milestone: FollowerMilestone) {
        self.milestone = milestone
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = 8
        identifier = NSUserInterfaceItemIdentifier("inchwise.today.follower-milestone")

        glyph = NSImageView(image: NSImage(systemSymbolName: milestone.crossedOn == nil ? "flag.checkered" : "party.popper",
                                           accessibilityDescription: nil) ?? NSImage())
        glyph.wantsLayer = true
        glyph.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        glyph.contentTintColor = milestone.crossedOn == nil ? .systemOrange : .systemPink

        let track = ThemedLayerView()
        track.cornerRadiusValue = 3
        track.dynamicBackgroundProvider = { NSColor.labelColor.withAlphaComponent(0.08) }
        fill.cornerRadiusValue = 3
        fill.dynamicBackgroundProvider = { NSColor.systemOrange }
        [track, fill].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        track.addSubview(fill)
        // A sliver (6 pt, the bar's rounding) for any progress at all; none for exactly on a round number.
        let share = CGFloat(min(max(milestone.progress, 0), 1))
        let filled = share > 0 ? max(6, Self.barWidth * share) : 0
        NSLayoutConstraint.activate([
            track.widthAnchor.constraint(equalToConstant: Self.barWidth),
            track.heightAnchor.constraint(equalToConstant: 6),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalToConstant: filled),
        ])

        let label = PanelUI.makeInlineCaption(milestone.text, size: 12.5, horizontalCompression: .defaultLow)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        let percent = Int((milestone.progress * 100).rounded(.down))
        toolTip = "从 \(FollowerMilestone.round(milestone.previous)) 到 \(FollowerMilestone.round(milestone.target)) 已走了 \(percent)%"
        [glyph, track, label].forEach(addArrangedSubview)
        setAccessibilityElement(true)
        setAccessibilityLabel(milestone.text)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// The bar's one-time fill: drawn at its final width (so a snapshot or Reduce Motion sees the real value) and
    /// scaled in from the left by a layer animation.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { popper?.cancel(); popper = nil }
        guard window != nil, Self.revealed.insert(milestone.target).inserted else { return }
        let duration = Motion.duration(0.9)
        guard duration > 0, let layer = fill.layer else { return }
        let grow = CABasicAnimation(keyPath: "transform.scale.x")
        grow.fromValue = 0.02
        grow.toValue = 1
        grow.duration = duration
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        layer.anchorPoint = .zero
        layer.add(grow, forKey: "milestone.reveal")
        flutter(after: duration * 0.75)
        if milestone.crossedOn != nil {
            popper = PanelUI.feedbackTimer(after: .milliseconds(Int(duration * 700))) { [weak self] in
                guard let self else { return }
                self.popper = nil
                Motion.confetti(from: self.glyph, pieces: 20, spread: 0.8)
            }
        }
    }

    /// The flag waves about its pole's foot: a few swings, each smaller than the last.
    private func flutter(after delay: CFTimeInterval) {
        guard let layer = glyph.layer, layer.bounds.width > 0 else { return }
        let foot = CGPoint(x: layer.bounds.minX + 2, y: layer.bounds.minY + 1)
        func swing(_ angle: CGFloat) -> NSValue {
            var t = CATransform3DMakeTranslation(foot.x, foot.y, 0)
            t = CATransform3DRotate(t, angle, 0, 0, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(t, -foot.x, -foot.y, 0))
        }
        let wave = CAKeyframeAnimation(keyPath: "transform")
        wave.values = [0, -0.32, 0.22, -0.12, 0.05, 0].map(swing)
        wave.duration = 1.1
        wave.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        wave.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(wave, forKey: "milestone.flutter")
    }
}
