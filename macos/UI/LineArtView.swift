import AppKit

/// Small line drawings for empty and waiting states, in the brand's stroke language (rounded 2 pt lines, one warm
/// seed dot). `play()` draws each stroke in turn and pops the dots; after that one part keeps moving gently (a pencil
/// bobbing, leaves swaying, film running). With 减弱动态效果 on the drawing simply fades in and holds still.
@MainActor
final class LineArtView: NSView {
    enum Art: Equatable {
        /// 复盘 before a video is picked: a frame with a rising line, and a pencil writing under it.
        case review
        /// No works yet: three cards fanning out, a play mark on the front one.
        case works
        /// A calendar day with nothing on it: a sprout growing out of a calendar page.
        case day
        /// Works on their way: a strip of film running through.
        case fetching
        /// Everything reviewed: a check drawing itself with sparks around it.
        case allDone
    }

    /// The drawing grid; the view scales it to its size.
    nonisolated static let grid = CGSize(width: 140, height: 100)

    var art: Art { didSet { if art != oldValue { rebuild(); if window != nil { play() } } } }
    var tint: NSColor { didSet { recolor() } }
    private let canvas = CALayer()
    /// Each piece with how it's coloured, in drawing order.
    private var pieces: [(layer: CAShapeLayer, role: Role)] = []
    private enum Role { case ink, faint, tint, seed }
    private var played = false
    /// Grid units to points; paths are scaled up front so every renderer draws them the same.
    private let k: CGFloat

    init(_ art: Art, tint: NSColor, size: CGSize = LineArtView.grid) {
        self.art = art
        self.tint = tint
        k = min(size.width / Self.grid.width, size.height / Self.grid.height)
        super.init(frame: NSRect(origin: .zero, size: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
        wantsLayer = true
        layer?.addSublayer(canvas)
        setAccessibilityElement(false)
        rebuild()
        watchReduceMotion()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.frame = CGRect(x: (bounds.width - Self.grid.width * k) / 2, y: (bounds.height - Self.grid.height * k) / 2,
                              width: Self.grid.width * k, height: Self.grid.height * k)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { pauseIdle() } else if !played { play() } else { resumeIdle() }
    }

    // The idle loop runs only while it can be seen, and not at all with 减弱动态效果 on.
    override func viewDidHide() { super.viewDidHide(); pauseIdle() }
    override func viewDidUnhide() { super.viewDidUnhide(); resumeIdle() }

    private func pauseIdle() { idleAnimations.forEach { $0.0.removeAnimation(forKey: "idle") } }

    private func resumeIdle() {
        guard played, window != nil, !isHiddenOrHasHiddenAncestor, !Motion.reduced else { return pauseIdle() }
        for (layer, animation) in idleAnimations where layer.animation(forKey: "idle") == nil {
            animation.beginTime = 0
            layer.add(animation, forKey: "idle")
        }
    }

    nonisolated(unsafe) private var motionObserver: NSObjectProtocol?

    private func watchReduceMotion() {
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.resumeIdle() } }
    }

    deinit { if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    /// Tests: how many pieces the drawing has, and whether its idle part is moving.
    var pieceCountForTest: Int { pieces.count }
    var isIdlingForTest: Bool { !idleAnimations.isEmpty && idleAnimations.allSatisfy { $0.0.animation(forKey: "idle") != nil } }

    // MARK: Drawing

    private func rebuild() {
        canvas.sublayers?.forEach { $0.removeFromSuperlayer() }
        pieces.removeAll()
        idleAnimations.removeAll()
        played = false
        switch art {
        case .review: drawReview()
        case .works: drawWorks()
        case .day: drawDay()
        case .fetching: drawFetching()
        case .allDone: drawAllDone()
        }
        recolor()
    }

    @discardableResult
    private func stroke(_ path: CGPath, _ role: Role = .ink, width: CGFloat = 2, in parent: CALayer? = nil) -> CAShapeLayer {
        let shape = CAShapeLayer()
        var scale = CGAffineTransform(scaleX: k, y: k)
        shape.path = path.copy(using: &scale)
        shape.fillColor = nil
        shape.lineWidth = width * k
        shape.lineCap = .round
        shape.lineJoin = .round
        (parent ?? canvas).addSublayer(shape)
        pieces.append((shape, role))
        return shape
    }

    @discardableResult
    private func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ role: Role = .seed, in parent: CALayer? = nil) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.bounds = CGRect(x: 0, y: 0, width: r * 2 * k, height: r * 2 * k)
        shape.position = CGPoint(x: x * k, y: y * k)
        shape.path = CGPath(ellipseIn: shape.bounds, transform: nil)
        (parent ?? canvas).addSublayer(shape)
        pieces.append((shape, role))
        return shape
    }

    private func lines(_ points: [(CGFloat, CGFloat)]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        return path
    }

    private func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
    }

    /// A group that moves as one (for an idle loop), pivoting at `anchor` in grid space.
    private func group(anchor: CGPoint) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: Self.grid.width * k, height: Self.grid.height * k)
        layer.anchorPoint = CGPoint(x: anchor.x / Self.grid.width, y: anchor.y / Self.grid.height)
        layer.position = CGPoint(x: anchor.x * k, y: anchor.y * k)
        canvas.addSublayer(layer)
        return layer
    }

    private func drawReview() {
        stroke(rounded(22, 30, 78, 56, 9))
        let play = CGMutablePath()
        play.addLines(between: [CGPoint(x: 55, y: 66), CGPoint(x: 55, y: 50), CGPoint(x: 68, y: 58)])
        play.closeSubpath()
        stroke(play, .faint)
        stroke(lines([(30, 40), (46, 47), (58, 43), (80, 62)]), .tint, width: 2.4)
        dot(80, 62, 3.4)
        stroke(lines([(22, 18), (34, 21), (46, 16), (58, 20), (70, 17)]), .faint)
        let pencil = group(anchor: CGPoint(x: 92, y: 20))
        stroke(lines([(92, 20), (96, 30), (118, 52), (124, 46), (102, 24), (92, 20)]), .ink, in: pencil)
        stroke(lines([(96, 30), (102, 24)]), .ink, in: pencil)
        stroke(lines([(113, 47), (119, 41)]), .tint, in: pencil)
        idle(pencil, "transform.translation.y", by: 2.5, period: 1.4)
    }

    private func drawWorks() {
        let fan = [(-0.16, 36.0, 26.0), (0.1, 52.0, 30.0)]
        for (angle, x, y) in fan {
            let card = group(anchor: CGPoint(x: x + 22, y: y))
            card.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            stroke(rounded(x, y, 44, 52, 7), .faint, in: card)
        }
        let front = group(anchor: CGPoint(x: 70, y: 22))
        stroke(rounded(46, 22, 48, 58, 8), .ink, in: front)
        let play = CGMutablePath()
        play.addLines(between: [CGPoint(x: 64, y: 60), CGPoint(x: 64, y: 42), CGPoint(x: 79, y: 51)])
        play.closeSubpath()
        stroke(play, .tint, width: 2.4, in: front)
        stroke(lines([(54, 30), (74, 30)]), .faint, in: front)
        dot(86, 72, 3.2, in: front)
        idle(front, "transform.translation.y", by: 2, period: 1.8)
    }

    private func drawDay() {
        stroke(rounded(34, 14, 72, 64, 9))
        stroke(lines([(34, 62), (106, 62)]), .faint)
        stroke(lines([(52, 70), (52, 84)]))
        stroke(lines([(88, 70), (88, 84)]))
        stroke(lines([(52, 26), (88, 26)]), .faint)
        let sprout = group(anchor: CGPoint(x: 70, y: 26))
        let stem = CGMutablePath()
        stem.move(to: CGPoint(x: 70, y: 26))
        stem.addCurve(to: CGPoint(x: 70, y: 50), control1: CGPoint(x: 66, y: 34), control2: CGPoint(x: 73, y: 42))
        stroke(stem, .tint, width: 2.4, in: sprout)
        let left = CGMutablePath()
        left.move(to: CGPoint(x: 70, y: 42))
        left.addQuadCurve(to: CGPoint(x: 56, y: 48), control: CGPoint(x: 60, y: 38))
        left.addQuadCurve(to: CGPoint(x: 70, y: 42), control: CGPoint(x: 64, y: 52))
        stroke(left, .tint, in: sprout)
        let right = CGMutablePath()
        right.move(to: CGPoint(x: 70, y: 48))
        right.addQuadCurve(to: CGPoint(x: 84, y: 54), control: CGPoint(x: 80, y: 44))
        right.addQuadCurve(to: CGPoint(x: 70, y: 48), control: CGPoint(x: 76, y: 58))
        stroke(right, .tint, in: sprout)
        dot(70, 26, 3)
        idle(sprout, "transform.rotation.z", by: 0.07, period: 2.2)
    }

    private func drawFetching() {
        stroke(lines([(14, 66), (126, 66)]))
        stroke(lines([(14, 34), (126, 34)]))
        // The running part: frames and sprocket holes, a frame wider than the strip, sliding one frame left forever.
        let strip = CALayer()
        strip.frame = CGRect(x: 14 * k, y: 34 * k, width: 112 * k, height: 32 * k)
        strip.masksToBounds = true
        canvas.addSublayer(strip)
        let film = CALayer()
        film.bounds = CGRect(x: 0, y: 0, width: (112 + 28) * k, height: 32 * k)
        film.anchorPoint = .zero
        film.position = .zero
        strip.addSublayer(film)
        for index in 0...5 {
            let x = CGFloat(index) * 28
            stroke(rounded(x + 6, 9, 16, 14, 3), index == 2 ? .tint : .faint, in: film)
            dot(x + 4, 28, 1.4, .faint, in: film)
            dot(x + 18, 28, 1.4, .faint, in: film)
            dot(x + 4, 4, 1.4, .faint, in: film)
            dot(x + 18, 4, 1.4, .faint, in: film)
        }
        dot(116, 76, 3.2)
        stroke(lines([(108, 82), (104, 86)]), .tint)
        stroke(lines([(124, 82), (128, 86)]), .tint)
        let run = CABasicAnimation(keyPath: "position.x")
        run.fromValue = 0
        run.toValue = -28 * k
        run.duration = 0.9
        run.repeatCount = .infinity
        run.isRemovedOnCompletion = false
        idleAnimations.append((film, run))
    }

    private func drawAllDone() {
        let ring = CGMutablePath()
        ring.addArc(center: CGPoint(x: 70, y: 50), radius: 28, startAngle: .pi * 0.6, endAngle: .pi * 0.6 - .pi * 2, clockwise: true)
        stroke(ring, .tint, width: 2.4)
        stroke(lines([(57, 50), (66, 41), (84, 60)]), .tint, width: 3)
        for (index, angle) in [0.25, 0.75, 1.25, 1.75].enumerated() {
            let a = CGFloat(angle) * .pi
            stroke(lines([(70 + cos(a) * 36, 50 + sin(a) * 36), (70 + cos(a) * 44, 50 + sin(a) * 44)]), index.isMultiple(of: 2) ? .ink : .faint)
        }
        dot(104, 76, 3.2)
        dot(36, 24, 2.4, .tint)
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1
        pulse.toValue = 1.25
        pulse.duration = 0.9
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.isRemovedOnCompletion = false
        if let seed = pieces.last(where: { $0.role == .seed })?.layer { idleAnimations.append((seed, pulse)) }
    }

    // MARK: Colour and motion

    private var idleAnimations: [(CALayer, CAAnimation)] = []

    private func idle(_ layer: CALayer, _ keyPath: String, by amount: CGFloat, period: CFTimeInterval) {
        let swing = CABasicAnimation(keyPath: keyPath)
        let span = keyPath.hasPrefix("transform.translation") ? amount * k : amount
        swing.fromValue = -span
        swing.toValue = span
        swing.duration = period / 2
        swing.autoreverses = true
        swing.repeatCount = .infinity
        swing.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        swing.isRemovedOnCompletion = false
        idleAnimations.append((layer, swing))
    }

    private func recolor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let colors: [Role: CGColor] = [.ink: SketchStyle.ink.withAlphaComponent(0.85).cgColor, .faint: SketchStyle.inkBorder.cgColor,
                                           .tint: SketchStyle.ink.cgColor, .seed: self.tint.cgColor]
            for (layer, role) in self.pieces {
                // Dots (given a size) are filled; lines are stroked.
                if layer.bounds.width > 0 { layer.fillColor = colors[role] } else { layer.strokeColor = colors[role] }
            }
        }
    }

    /// Draw it: strokes in turn, then dots, then the idle loop. Safe to call again (it starts over).
    func play() {
        played = true
        idleAnimations.forEach { $0.0.removeAnimation(forKey: "idle") }
        let now = CACurrentMediaTime()
        guard !Motion.reduced else {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.2
            canvas.add(fade, forKey: "fade")
            return
        }
        var delay: CFTimeInterval = 0.05
        for (layer, _) in pieces {
            if layer.bounds.width > 0 {
                layer.add(Motion.bounceIn(at: now + delay, overshoot: 1.3), forKey: "draw")
                delay += 0.03
            } else {
                let draw = CABasicAnimation(keyPath: "strokeEnd")
                draw.fromValue = 0
                draw.toValue = 1
                draw.duration = 0.42
                draw.timingFunction = Motion.easeOut
                draw.beginTime = now + delay
                draw.fillMode = .backwards
                layer.add(draw, forKey: "draw")
                delay += 0.11
            }
        }
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        for (layer, animation) in idleAnimations {
            animation.beginTime = now + delay + 0.1
            layer.add(animation, forKey: "idle")
        }
    }
}
