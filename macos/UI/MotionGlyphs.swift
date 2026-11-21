import AppKit

/// A 14 pt vector glyph that says what a background job is doing, drawn with stroked paths: an arc turning while it
/// works, a circle and check that draw themselves when it's done (then fade away), a circle and 「!」 when it needs a
/// look. With 减弱动态效果 on (or turned on mid-job), the arc holds still and the marks simply appear.
///
/// It also keeps the jobs it stands for (今天's two ways of refreshing): it turns while any runs, and when the last
/// one ends shows the worst of their results — one failing is not hidden by another succeeding — with each job's
/// problem kept for the note beside it.
@MainActor
final class MotionGlyphView: NSView {
    enum State: Equatable { case idle, working, done, problem }
    /// What a finished job found: nothing to report, counts came in, or something needs a look.
    enum Result: Int, Comparable {
        case nothing, done, problem
        static func < (a: Result, b: Result) -> Bool { a.rawValue < b.rawValue }
    }

    private(set) var state: State = .idle
    private let spin = CALayer()
    private let ring = CAShapeLayer()
    private let mark = CAShapeLayer()
    private var settle: Task<Void, Never>?
    /// A check waiting to step aside once someone can see it (it finished while 今天 was hidden).
    private var settlePending = false
    private var running: Set<String> = []
    private var finished = Result.nothing
    private var problems: [String: String] = [:]
    /// Whether a job that brought something in ends with confetti (今天's refreshes).
    var celebrates = false
    /// Spoken when the last job ends, for VoiceOver (the glyph itself is decoration).
    var announcements: (done: String, problem: String) = ("已刷新", "刷新遇到问题")
    static let side: CGFloat = 14

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.side).isActive = true
        heightAnchor.constraint(equalToConstant: Self.side).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        wantsLayer = true
        for shape in [ring, mark] {
            shape.fillColor = nil
            shape.lineWidth = 1.6
            shape.lineCap = .round
            shape.lineJoin = .round
        }
        spin.addSublayer(ring)
        layer?.addSublayer(spin)
        layer?.addSublayer(mark)
        setAccessibilityElement(false)
        isHidden = true
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionPreferenceChanged),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @objc private func motionPreferenceChanged() {
        if Motion.reduced { spin.removeAnimation(forKey: "glyph.turn") }
    }

    /// The problems of the jobs since the glyph last went quiet, one per line, for the note beside it.
    var problemText: String? { problems.isEmpty ? nil : problems.keys.sorted().compactMap { problems[$0] }.joined(separator: "\n") }
    var isRunning: Bool { !running.isEmpty }
    /// Tests: the turning arc is animating, and the mark has a path to draw.
    var isTurningForTest: Bool { spin.animation(forKey: "glyph.turn") != nil }
    var hasMarkForTest: Bool { !(mark.path?.isEmpty ?? true) }

    func begin(_ job: String) {
        if running.isEmpty { finished = .nothing; problems.removeAll() }
        running.insert(job)
        set(.working)
    }

    func finish(_ job: String, _ result: Result, problem: String? = nil) {
        guard running.remove(job) != nil else { return }
        finished = max(finished, problem == nil ? result : .problem)
        problems[job] = problem
        guard running.isEmpty else { return }
        let outcome: State = finished == .problem ? .problem : finished == .done ? .done : .idle
        set(outcome)
        guard outcome != .idle else { return }
        // A job that brought something in ends with a small burst of confetti from the check.
        if outcome == .done, celebrates, window?.isVisible == true, !isHiddenOrHasHiddenAncestor {
            Motion.confetti(from: self, pieces: 16, spread: 0.7)
        }
        let text = outcome == .done ? announcements.done : announcements.problem
        NSAccessibility.post(element: NSApp?.mainWindow ?? self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        settleWhenSeen()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        settleWhenSeen()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        applyGeometry()
    }

    private func applyGeometry() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spin.frame = bounds
        ring.frame = bounds
        mark.frame = bounds
        ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        mark.path = markPath()
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func set(_ next: State) {
        guard next != state else { return }
        state = next
        settle?.cancel()
        settle = nil
        settlePending = next == .done
        spin.removeAllAnimations(); ring.removeAllAnimations(); mark.removeAllAnimations(); layer?.removeAllAnimations()
        isHidden = next == .idle
        alphaValue = 1
        applyGeometry()
        updateColors()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch next {
        case .idle: break
        case .working:
            ring.strokeStart = 0; ring.strokeEnd = 0.72; mark.strokeEnd = 0
            if !Motion.reduced {
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                turn.fromValue = 0
                turn.toValue = -2 * Double.pi   // clockwise in AppKit's y-up layers
                turn.duration = 0.9
                turn.repeatCount = .infinity
                spin.add(turn, forKey: "glyph.turn")
            }
        case .done, .problem:
            ring.strokeStart = 0; ring.strokeEnd = 1; mark.strokeEnd = 1
            if !Motion.reduced {
                draw(ring, duration: 0.32, delay: 0)
                draw(mark, duration: 0.24, delay: 0.22)
                Motion.pop(self, from: 0.7)
            }
        }
        CATransaction.commit()
        settleWhenSeen()
    }

    /// A finished job's check stays a moment where it can be seen, then the glyph steps aside.
    private func settleWhenSeen() {
        guard settlePending, settle == nil, state == .done, window != nil, !isHiddenOrHasHiddenAncestor else { return }
        settlePending = false
        settle = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard let self, !Task.isCancelled, self.state == .done else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = Motion.duration(0.3)
                self.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated { if self?.state == .done { self?.set(.idle) } }
            })
        }
    }

    private func draw(_ shape: CAShapeLayer, duration: CFTimeInterval, delay: CFTimeInterval) {
        let stroke = CABasicAnimation(keyPath: "strokeEnd")
        stroke.fromValue = 0
        stroke.toValue = 1
        stroke.duration = duration
        stroke.beginTime = shape.convertTime(CACurrentMediaTime(), from: nil) + delay
        stroke.fillMode = .backwards
        stroke.timingFunction = Motion.easeOut
        shape.add(stroke, forKey: "glyph.draw")
    }

    /// The check (done) or 「!」 (problem), in the layer's y-up space.
    private func markPath() -> CGPath {
        let path = CGMutablePath()
        let b = bounds
        switch state {
        case .done:
            path.move(to: CGPoint(x: b.minX + 4.3, y: b.midY + 0.2))
            path.addLine(to: CGPoint(x: b.minX + 6.3, y: b.midY - 2))
            path.addLine(to: CGPoint(x: b.maxX - 4, y: b.midY + 2.4))
        case .problem:
            path.move(to: CGPoint(x: b.midX, y: b.midY + 3))
            path.addLine(to: CGPoint(x: b.midX, y: b.midY - 0.6))
            path.move(to: CGPoint(x: b.midX, y: b.midY - 3))
            path.addLine(to: CGPoint(x: b.midX, y: b.midY - 3.1))
        case .idle, .working: break
        }
        return path
    }

    private func updateColors() {
        let color: NSColor = switch state {
        case .done: .systemGreen
        case .problem: .systemOrange
        case .idle, .working: .secondaryLabelColor
        }
        var resolved = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeColor = resolved
        mark.strokeColor = resolved
        CATransaction.commit()
    }
}

/// A count that changed since it was last shown rolls to its new value (about two thirds of a second, easing out),
/// so a refresh reads as numbers moving rather than text swapping. The first showing and 减弱动态效果 simply set the
/// text. A page rebuilt mid-roll hands its new label to the roll already under way, and a new value starts from
/// the number on screen.
@MainActor
enum CountRoll {
    @MainActor private final class Roll {
        weak var label: NSTextField?
        let from: Int, to: Int, start: CFTimeInterval
        let format: (Int) -> String
        var timer: DispatchSourceTimer?
        var written = ""
        static let duration = 0.66
        init(label: NSTextField, from: Int, to: Int, format: @escaping (Int) -> String) {
            self.label = label; self.from = from; self.to = to; self.format = format; start = CACurrentMediaTime()
        }
        var progress: Double { min(1, (CACurrentMediaTime() - start) / Self.duration) }
        var current: Int { from + Int((Double(to - from) * (1 - pow(1 - progress, 3))).rounded()) }
        /// Writes only when the text changes (most ticks round to the same number).
        func show(_ value: Int) {
            let text = format(value)
            guard text != written || label?.stringValue != text else { return }
            written = text
            label?.stringValue = text
        }
    }
    private static var shown: [String: Int] = [:]
    private static var rolls: [String: Roll] = [:]

    static func run(_ label: NSTextField, key: String, to value: Int, format: @escaping (Int) -> String) {
        if let roll = rolls[key], roll.to == value, roll.progress < 1 {
            roll.label = label
            roll.written = ""
            roll.show(roll.current)
            return
        }
        let from = rolls[key].map(\.current) ?? shown[key]
        rolls.removeValue(forKey: key)?.timer?.cancel()
        shown[key] = value
        label.stringValue = format(value)
        guard let from, from != value, !Motion.reduced else { return }
        let roll = Roll(label: label, from: from, to: value, format: format)
        roll.show(from)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16))
        timer.setEventHandler { [weak roll] in
            MainActor.assumeIsolated {
                guard let roll, roll.progress < 1, roll.label != nil else {
                    roll?.show(value)
                    if rolls[key] === roll { rolls.removeValue(forKey: key)?.timer?.cancel() }
                    return
                }
                roll.show(roll.current)
            }
        }
        roll.timer = timer
        rolls[key] = roll
        timer.resume()
    }

    /// The value last shown under `key` (tests).
    static func shownValue(_ key: String) -> Int? { shown[key] }
}
