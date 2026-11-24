import AppKit

/// The livelier half of the motion vocabulary (numbers rolling to their value are `CountRoll`): a page arriving, and a small
/// burst of vector confetti when something is finished (a refresh that brought counts, a review written up, a
/// milestone passed). With 减弱动态效果 on, pages fade and there is no confetti.
@MainActor
extension Motion {
    /// A page you move to: quick, restrained, centred arrival — fades in with a 6 pt rise and 0.992× centred settle so
    /// repeated ⌘1–⌘4 switches feel crisp and never drift toward the bottom-left corner.
    static func pageEnter(_ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.animation(forKey: "motion.fade") != nil ? (layer.presentation()?.opacity ?? 0.35) : 0
        fade.toValue = 1
        fade.duration = reduced ? quick : reveal
        fade.timingFunction = easeOut
        fade.fillMode = .backwards
        layer.add(fade, forKey: "motion.fade")
        guard !reduced else { return }
        let below = (view.superview?.isFlipped ?? false) ? CGFloat(6) : CGFloat(-6)
        let fromTransform = CATransform3DConcat(scale(0.992, in: layer.bounds), CATransform3DMakeTranslation(0, below, 0))
        let settle = smoothSpring(keyPath: "transform")
        settle.fromValue = NSValue(caTransform3D: fromTransform)
        settle.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        settle.fillMode = .backwards
        layer.add(settle, forKey: "motion.settle")
    }

    /// Grow from nothing past full size and settle back: a spring's shape as keyframes, so it holds its start
    /// before `beginTime` and draws the same in every renderer.
    static func bounceIn(at beginTime: CFTimeInterval, overshoot: CGFloat = 1.18, duration: CFTimeInterval = 0.42) -> CAAnimation {
        let bounce = CAKeyframeAnimation(keyPath: "transform.scale")
        bounce.values = [0.01, overshoot, 1 - (overshoot - 1) * 0.35, 1]
        bounce.keyTimes = [0, 0.55, 0.8, 1]
        bounce.timingFunctions = [easeOut, CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        bounce.duration = duration
        bounce.beginTime = beginTime
        bounce.fillMode = .backwards
        return bounce
    }

    // MARK: Confetti

    /// A calendar turning to the next (or previous) month: the new page slides in over the old one from that side.
    static func pageTurn(_ view: NSView, forward: Bool) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let turn = CATransition()
        if reduced {
            turn.type = .fade
            turn.duration = quick
        } else {
            turn.type = .push
            turn.subtype = forward ? .fromRight : .fromLeft
            turn.duration = calm
        }
        turn.timingFunction = easeOut
        layer.add(turn, forKey: "motion.pageTurn")
    }

    /// The brand ramp: warm seed, sunflower orange, rose, violet, mint.
    static let confettiColors: [NSColor] = [
        BrandGlyphs.seed,
        NSColor(srgbRed: 1, green: 0.48, blue: 0.24, alpha: 1),
        NSColor(srgbRed: 0.94, green: 0.32, blue: 0.56, alpha: 1),
        NSColor(srgbRed: 0.55, green: 0.42, blue: 1, alpha: 1),
        NSColor(srgbRed: 0.18, green: 0.78, blue: 0.6, alpha: 1),
    ]

    /// A burst of small vector shapes (dots, strips, triangles and squiggles) thrown up from `view`'s centre, falling
    /// and spinning out within about a second. Drawn above the window's content; removed when done.
    static func confetti(from view: NSView, pieces: Int = 22, spread: CGFloat = 1) {
        guard !reduced, canCelebrate(view), let content = view.window?.contentView else { return }
        content.wantsLayer = true
        guard let host = content.layer else { return }
        // A layer-backed view's layer shares its coordinates (AppKit flips the layer of a flipped view), so only
        // which way is "up" depends on that.
        let origin = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: content)
        confetti(at: origin, in: host, up: content.isFlipped ? -1 : 1, pieces: pieces, spread: spread)
    }

    /// Someone can see `view` right now: its window is on screen, not minimized or covered, and no ancestor is hidden
    /// (a page you've moved away from). Otherwise a celebration would play to nobody.
    static func canCelebrate(_ view: NSView) -> Bool {
        guard let window = view.window, window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible) else { return false }
        return !view.isHiddenOrHasHiddenAncestor
    }

    /// The burst itself, from `origin` in `host`'s coordinates (`up` is +1 when y grows upward).
    static func confetti(at origin: CGPoint, in host: CALayer, up: CGFloat, pieces: Int, spread: CGFloat,
                         now: CFTimeInterval = CACurrentMediaTime()) {
        let burst = CALayer()
        burst.frame = host.bounds
        burst.zPosition = 1_000
        var generator = SystemRandomNumberGenerator()
        func random(_ range: ClosedRange<CGFloat>) -> CGFloat { CGFloat.random(in: range, using: &generator) }
        var longest: CFTimeInterval = 0
        for index in 0..<pieces {
            let piece = CAShapeLayer()
            let color = confettiColors[index % confettiColors.count].cgColor
            switch index % 4 {
            case 0:
                piece.path = CGPath(ellipseIn: CGRect(x: -2.5, y: -2.5, width: 5, height: 5), transform: nil)
                piece.fillColor = color
            case 1:
                piece.path = CGPath(roundedRect: CGRect(x: -4, y: -1.5, width: 8, height: 3), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
                piece.fillColor = color
            case 2:
                let triangle = CGMutablePath()
                triangle.addLines(between: [CGPoint(x: 0, y: 3.5), CGPoint(x: 3.2, y: -2.2), CGPoint(x: -3.2, y: -2.2)])
                triangle.closeSubpath()
                piece.path = triangle
                piece.fillColor = color
            default:
                let squiggle = CGMutablePath()
                squiggle.move(to: CGPoint(x: -5, y: 0))
                squiggle.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: -3.5, y: 3), control2: CGPoint(x: -1.5, y: 3))
                squiggle.addCurve(to: CGPoint(x: 5, y: 0), control1: CGPoint(x: 1.5, y: -3), control2: CGPoint(x: 3.5, y: -3))
                piece.path = squiggle
                piece.fillColor = nil
                piece.strokeColor = color
                piece.lineWidth = 1.6
                piece.lineCap = .round
            }
            piece.position = origin
            piece.opacity = 0
            burst.addSublayer(piece)

            // Up and out along an arc, then down past where it started.
            let angle = random(-0.5...0.5) * .pi * 0.9 * spread + .pi / 2
            let reach = random(60...130) * spread
            let peak = CGPoint(x: origin.x + cos(angle) * reach, y: origin.y + up * sin(angle) * reach)
            let land = CGPoint(x: peak.x + cos(angle) * reach * 0.35, y: origin.y - up * random(10...50))
            let path = CGMutablePath()
            path.move(to: origin)
            // A quadratic only reaches halfway to its control point: aim high so the arc tops out near `reach`.
            path.addQuadCurve(to: land, control: CGPoint(x: peak.x, y: origin.y + up * reach * 1.8))
            let duration = CFTimeInterval(random(0.85...1.25))
            let delay = CFTimeInterval(index) * 0.008

            let fly = CAKeyframeAnimation(keyPath: "position")
            fly.path = path
            fly.timingFunction = CAMediaTimingFunction(controlPoints: 0.15, 0.6, 0.35, 1)
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = random(-1...1)
            spin.toValue = random(-1...1) + (index.isMultiple(of: 2) ? 1 : -1) * .pi * random(2...4)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.06, 0.7, 1]
            let group = CAAnimationGroup()
            group.animations = [fly, spin, fade]
            group.duration = duration
            group.beginTime = now + delay
            group.fillMode = .backwards
            piece.add(group, forKey: "confetti")
            longest = max(longest, duration + delay)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak burst] in burst?.removeFromSuperlayer() }
        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = 1
        hold.toValue = 1
        hold.duration = longest
        burst.add(hold, forKey: "hold")
        host.addSublayer(burst)
        CATransaction.commit()
    }
}
