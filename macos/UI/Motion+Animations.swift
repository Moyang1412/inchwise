import AppKit

/// Small, shared motion vocabulary: things enter by fading in while rising a few points on a soft spring, lines draw
/// in from the left, and pressed surfaces dip slightly. With 减弱动态效果 on, everything becomes a short fade.
@MainActor
extension Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static let easeOut = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)

    /// Fade in and rise `offset` pt into place, starting `delay` seconds from now.
    static func enter(_ view: NSView, delay: CFTimeInterval = 0, offset: CGFloat = 8) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let begin = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = reduced ? 0.16 : 0.26
        fade.timingFunction = easeOut
        fade.beginTime = begin
        fade.fillMode = .backwards
        layer.add(fade, forKey: "motion.fade")
        guard !reduced else { return }
        // "Below" is +y in a flipped superview's layer space and −y otherwise.
        let below = (view.superview?.isFlipped ?? false) ? offset : -offset
        let rise = CASpringAnimation(keyPath: "transform.translation.y")
        rise.fromValue = below
        rise.toValue = 0
        rise.mass = 1
        rise.stiffness = 240
        rise.damping = 24
        rise.duration = rise.settlingDuration
        rise.beginTime = begin
        rise.fillMode = .backwards
        layer.add(rise, forKey: "motion.rise")
    }

    /// Reveal a chart left to right, as if the line were being drawn.
    static func drawIn(_ view: NSView, delay: CFTimeInterval = 0, duration: CFTimeInterval = 0.62) {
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
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.7, 0.2, 1)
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
    static func pop(_ view: NSView, delay: CFTimeInterval = 0, from: CGFloat = 0.84) {
        guard !reduced else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: scale(from, in: layer.bounds))
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = 1
        spring.stiffness = 320
        spring.damping = 18
        spring.duration = spring.settlingDuration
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
            animation.duration = 0.12
            animation.timingFunction = easeOut
        } else {
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 1
            spring.stiffness = 380
            spring.damping = 16
            spring.duration = spring.settlingDuration
            animation = spring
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
