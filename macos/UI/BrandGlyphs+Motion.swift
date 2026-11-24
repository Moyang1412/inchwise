import AppKit

/// A sidebar tile redrawing itself when you move to its page: each stroke draws in turn, dots pop in, and the warm
/// seed lands last with a little bounce. 今天's seeds spiral out from the centre. The animated copy sits over the static
/// tile and is removed when it ends, so what's left is the same image as before. With 减弱动态效果 on it doesn't run.
@MainActor
extension BrandGlyphs {
    static func animate(_ mode: WorkspaceMode, over view: NSView) {
        guard !Motion.reduced else { return }
        view.wantsLayer = true
        guard let host = view.layer, host.bounds.width > 0, host.bounds.height > 0 else { return }
        host.sublayers?.filter { $0.name == "glyph.motion" }.forEach { $0.removeFromSuperlayer() }

        let side = min(host.bounds.width, host.bounds.height)
        guard side > 0 else { return }
        let scale = side / 22
        let overlay = CALayer()
        overlay.name = "glyph.motion"
        overlay.frame = CGRect(x: (host.bounds.width - side) / 2, y: (host.bounds.height - side) / 2, width: side, height: side)
        overlay.contentsScale = view.window?.backingScaleFactor ?? 2
        var inkColor = NSColor.labelColor.cgColor
        let accentColor = gradient(for: mode).0.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            overlay.contents = blankTile(for: mode, size: side, appearance: view.effectiveAppearance).layerContents(forContentsScale: overlay.contentsScale)
            inkColor = SketchStyle.ink.cgColor
        }
        let art = CALayer()
        art.frame = overlay.bounds
        overlay.addSublayer(art)
        // Paths are scaled up front (not with a layer transform) so every renderer draws them the same.
        var grow = CGAffineTransform(scaleX: scale, y: scale)

        let start = CACurrentMediaTime()
        var delay: CFTimeInterval = 0.04
        let parts = parts(for: mode)
        let spiral = mode == .inbox
        for (index, part) in parts.enumerated() {
            switch part {
            case let .stroke(path, alpha):
                let shape = CAShapeLayer()
                shape.path = path.copy(using: &grow)
                shape.fillColor = nil
                shape.strokeColor = inkColor.copy(alpha: alpha)
                shape.lineWidth = 1.5 * scale
                shape.lineCap = .round
                shape.lineJoin = .round
                art.addSublayer(shape)
                let draw = CABasicAnimation(keyPath: "strokeEnd")
                draw.fromValue = 0
                draw.toValue = 1
                draw.duration = 0.26
                draw.timingFunction = Motion.easeOut
                draw.beginTime = start + delay
                draw.fillMode = .backwards
                shape.add(draw, forKey: "draw")
                delay += 0.09
            case let .dot(center, radius, seed):
                let dot = CAShapeLayer()
                let place = center.applying(grow)
                dot.bounds = CGRect(x: 0, y: 0, width: radius * 2 * scale, height: radius * 2 * scale)
                dot.position = place
                dot.path = CGPath(ellipseIn: dot.bounds, transform: nil)
                dot.fillColor = seed ? accentColor : inkColor
                art.addSublayer(dot)
                dot.add(Motion.bounceIn(at: start + delay, overshoot: seed ? 1.3 : 1.15), forKey: "grow")
                if spiral, index > 0 {
                    // Seeds travel out from the centre along their spiral arm.
                    let travel = CABasicAnimation(keyPath: "position")
                    travel.fromValue = CGPoint(x: 11, y: 11).applying(grow)
                    travel.toValue = place
                    travel.duration = 0.34
                    travel.timingFunction = Motion.easeOut
                    travel.beginTime = start + delay
                    travel.fillMode = .backwards
                    dot.add(travel, forKey: "travel")
                }
                if seed {
                    // The seed drops in from above and settles.
                    let drop = CAKeyframeAnimation(keyPath: "position.y")
                    drop.values = [place.y + 5 * scale, place.y - 0.8 * scale, place.y + 0.3 * scale, place.y]
                    drop.keyTimes = [0, 0.55, 0.8, 1]
                    drop.duration = 0.46
                    drop.beginTime = start + delay
                    drop.fillMode = .backwards
                    dot.add(drop, forKey: "drop")
                }
                delay += spiral ? 0.035 : 0.08
            }
        }
        if spiral {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = -0.9
            turn.toValue = 0
            turn.duration = 0.7
            turn.timingFunction = Motion.easeOut
            let pivot = CALayer()
            pivot.frame = art.frame
            art.frame = pivot.bounds
            pivot.addSublayer(art)
            overlay.addSublayer(pivot)
            pivot.add(turn, forKey: "turn")
        }

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak overlay] in overlay?.removeFromSuperlayer() }
        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = 1
        hold.toValue = 1
        hold.duration = delay + 0.6
        overlay.add(hold, forKey: "hold")
        host.addSublayer(overlay)
        CATransaction.commit()
        Motion.pop(view, from: 0.86)
    }
}
