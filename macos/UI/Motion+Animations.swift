import AppKit

/// Unified motion language: one set of curves and springs across the app. Things enter with a subtle rise and
/// interruptible fade, content swaps crossfade cleanly without layout jitter, pressed controls dip and rebound on a
/// crisp spring, and Reduce Motion replaces movement with quick opacity fades (or instant snaps).
@MainActor
extension Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static let easeOut = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
    static let standardCurve = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)

    /// Crisp tactile spring: button rebound, step completion, badge tap, panel entrance.
    static func snappySpring(keyPath: String) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 1
        spring.stiffness = 420
        spring.damping = 30
        spring.duration = spring.settlingDuration
        return spring
    }

    /// Smooth, critically-damped spring: cards entering, progress filling, toast lifting into place.
    static func smoothSpring(keyPath: String) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 1
        spring.stiffness = 280
        spring.damping = 28
        spring.duration = spring.settlingDuration
        return spring
    }

    /// Slightly livelier spring for moments of completion (checkmarks, avatars popping into a peek).
    static func playfulSpring(keyPath: String) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 1
        spring.stiffness = 340
        spring.damping = 20
        spring.duration = spring.settlingDuration
        return spring
    }

    /// Fade in and rise `offset` pt into place, starting `delay` seconds from now. Interruptible: if called while an
    /// earlier entrance is mid-flight, it continues from the current presentation opacity rather than flashing back to 0.
    static func enter(_ view: NSView, delay: CFTimeInterval = 0, offset: CGFloat = 8) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let begin = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        let currentOpacity = delay == 0 ? (layer.presentation()?.opacity ?? 0) : 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = delay == 0 && layer.animation(forKey: "motion.fade") != nil ? currentOpacity : 0
        fade.toValue = 1
        fade.duration = reduced ? quick : standard
        fade.timingFunction = easeOut
        fade.beginTime = begin
        fade.fillMode = .backwards
        layer.add(fade, forKey: "motion.fade")
        guard !reduced, offset != 0 else { return }
        // "Below" is +y in a flipped superview's layer space and −y otherwise.
        let below = (view.superview?.isFlipped ?? false) ? offset : -offset
        let rise = smoothSpring(keyPath: "transform.translation.y")
        rise.fromValue = below
        rise.toValue = 0
        rise.beginTime = begin
        rise.fillMode = .backwards
        layer.add(rise, forKey: "motion.rise")
    }

    /// Subtle, interruptible crossfade when a view's content or chart mode changes in place.
    static func crossfade(_ view: NSView, duration: TimeInterval = quick, key: String = "motion.crossfade") {
        let resolved = self.duration(duration)
        guard resolved > 0 else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = resolved
        fade.timingFunction = easeOut
        layer.add(fade, forKey: key)
    }

    /// Spotlight-style floating panel entrance (⌘K command palette).
    static func presentPanel(_ window: NSWindow) {
        guard let content = window.contentView else { return }
        let resolved = duration(reveal)
        guard resolved > 0 else { window.alphaValue = 1; return }
        content.wantsLayer = true
        if let layer = content.layer, !layer.bounds.isEmpty {
            let pop = snappySpring(keyPath: "transform")
            pop.fromValue = NSValue(caTransform3D: scale(0.97, in: layer.bounds))
            pop.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            layer.add(pop, forKey: "motion.panel")
        }
        window.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = resolved
            ctx.timingFunction = easeOut
            window.animator().alphaValue = 1
        }
    }

    /// Smoothly reveals or collapses an inline disclosure region without jarring jumps.
    static func setRevealed(_ view: NSView, shown: Bool, in container: NSView? = nil) {
        let resolved = duration(reveal)
        guard resolved > 0, view.window != nil || container?.window != nil else {
            view.isHidden = !shown
            view.alphaValue = shown ? 1 : 0
            return
        }
        if shown {
            view.isHidden = false
            view.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = resolved
                ctx.timingFunction = easeOut
                ctx.allowsImplicitAnimation = true
                view.animator().alphaValue = 1
                container?.layoutSubtreeIfNeeded()
            }
        } else {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = resolved
                ctx.timingFunction = easeOut
                ctx.allowsImplicitAnimation = true
                view.animator().alphaValue = 0
                container?.layoutSubtreeIfNeeded()
            }, completionHandler: { [weak view] in
                MainActor.assumeIsolated {
                    guard let view, view.alphaValue <= 0.01 else { return }
                    view.isHidden = true
                    view.alphaValue = 1
                }
            })
        }
    }

    /// Reveal a chart left to right, as if the line were being drawn.
    static func drawIn(_ view: NSView, delay: CFTimeInterval = 0, duration: CFTimeInterval = Motion.chartDraw) {
        guard !reduced else { return }
        view.wantsLayer = true
        guard let layer = view.layer, layer.bounds.width > 0 else { return }
        let mask = CAShapeLayer()
        mask.path = CGPath(rect: layer.bounds, transform: nil)
        mask.fillColor = NSColor.black.cgColor
        mask.anchorPoint = CGPoint(x: 0, y: 0.5)
        mask.frame = layer.bounds
        layer.mask = mask
        let grow = CABasicAnimation(keyPath: "transform.scale.x")
        grow.fromValue = 0.001
        grow.toValue = 1
        grow.duration = duration
        grow.timingFunction = easeOut
        grow.beginTime = mask.convertTime(CACurrentMediaTime(), from: nil) + delay
        grow.fillMode = .backwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak layer, weak mask] in
            if let layer, layer.mask === mask { layer.mask = nil }
        }
        mask.add(grow, forKey: "motion.draw")
        CATransaction.commit()
    }

    /// A small spring "pop" from `from`× to full size around the view's centre.
    static func pop(_ view: NSView, delay: CFTimeInterval = 0, from: CGFloat = 0.86) {
        guard !reduced else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let spring = playfulSpring(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: scale(from, in: layer.bounds))
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        spring.fillMode = .backwards
        layer.add(spring, forKey: "motion.pop")
    }

    /// Press feedback: dip to `amount`× on mouse-down, spring back on release.
    static func press(_ view: NSView, down: Bool, amount: CGFloat = 0.975) {
        guard !reduced, let layer = view.layer else { return }
        let target = down ? scale(amount, in: layer.bounds) : CATransform3DIdentity
        let current = layer.presentation()?.transform ?? layer.transform
        let animation: CABasicAnimation
        if down {
            animation = CABasicAnimation(keyPath: "transform")
            animation.duration = quick
            animation.timingFunction = easeOut
        } else {
            animation = snappySpring(keyPath: "transform")
        }
        animation.fromValue = NSValue(caTransform3D: current)
        animation.toValue = NSValue(caTransform3D: target)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()
        layer.add(animation, forKey: "motion.press")
    }

    /// AppKit layers anchor at the bottom-left corner, so scale about the centre explicitly.
    static func scale(_ factor: CGFloat, in bounds: CGRect) -> CATransform3D {
        let cx = bounds.midX, cy = bounds.midY
        var t = CATransform3DMakeTranslation(cx, cy, 0)
        t = CATransform3DScale(t, factor, factor, 1)
        return CATransform3DTranslate(t, -cx, -cy, 0)
    }
}
