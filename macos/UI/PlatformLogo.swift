import AppKit

/// Each platform's mark as a small app-icon tile — its own colour and glyph, drawn here (no image files, nothing
/// fetched), so a row reads 「[B站 logo] B站」 the way the phone's home screen does. The same tile in light and dark.
enum PlatformLogo {
    private static var cache: [String: NSImage] = [:]

    /// A square tile `size` points wide; unknown platforms get a grey tile with their first character.
    static func image(for platform: String?, size: CGFloat = 14) -> NSImage {
        let name = PanelUI.displayPlatformName(platform)
        let side = max(8, size.isFinite ? size : 14)
        let key = "\(name)#\(side)"
        if let cached = cache[key] { return cached }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            draw(name, in: rect)
            return true
        }
        image.accessibilityDescription = name
        cache[key] = image
        return image
    }

    /// The tile as an inline text attachment, sitting on the text's centre line.
    static func attachment(for platform: String?, font: NSFont) -> NSAttributedString {
        let side = (font.capHeight + 5).rounded()
        let attachment = NSTextAttachment()
        attachment.image = image(for: platform, size: side)
        attachment.bounds = NSRect(x: 0, y: ((font.capHeight - side) / 2).rounded(), width: side, height: side)
        return NSAttributedString(attachment: attachment)
    }

    // MARK: - Drawing (unit square, y down)

    private static func draw(_ name: String, in rect: NSRect) {
        let s = rect.width
        let tile = NSBezierPath(roundedRect: rect, xRadius: s * 0.24, yRadius: s * 0.24)
        NSGraphicsContext.saveGraphicsState()
        tile.addClip()
        background(name).draw(in: tile, angle: -45)
        if name == "TikTok" {
            let cyanRim = NSColor(srgbRed: 0.145, green: 0.957, blue: 0.933, alpha: 0.92)
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: max(1, s * 0.24 - 0.5), yRadius: max(1, s * 0.24 - 0.5))
            edge.lineWidth = max(1.0, s * 0.08)
            cyanRim.setStroke()
            edge.stroke()
        } else if ["抖音", "X"].contains(name) {
            // Near-black tiles keep a faint edge so they don't sink into a dark page.
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: s * 0.24 - 0.5, yRadius: s * 0.24 - 0.5)
            edge.lineWidth = 1
            NSColor(white: 1, alpha: 0.28).setStroke()
            edge.stroke()
        } else {
            // Subtle crisp ink rim so every brand stamp matches the monochrome sketchbook line weight.
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: max(1, s * 0.24 - 0.5), yRadius: max(1, s * 0.24 - 0.5))
            edge.lineWidth = 1
            NSColor(white: 0.08, alpha: 0.28).setStroke()
            edge.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        let white = NSColor.white
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        func stroke(_ path: NSBezierPath, _ width: CGFloat, _ color: NSColor = white, cap: NSBezierPath.LineCapStyle = .round) {
            path.lineWidth = width * s
            path.lineCapStyle = cap
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
        }
        func line(_ a: NSPoint, _ b: NSPoint) -> NSBezierPath {
            let path = NSBezierPath()
            path.move(to: a)
            path.line(to: b)
            return path
        }
        func oval(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: rect.minX + (cx - rx) * s, y: rect.minY + (cy - ry) * s, width: 2 * rx * s, height: 2 * ry * s))
        }

        switch name {
        case "B站":
            // The little TV: an outlined screen, two antennae, two eyes.
            let body = NSBezierPath(roundedRect: NSRect(x: rect.minX + 0.17 * s, y: rect.minY + 0.34 * s, width: 0.66 * s, height: 0.46 * s),
                                    xRadius: 0.11 * s, yRadius: 0.11 * s)
            stroke(body, 0.08)
            stroke(line(p(0.38, 0.33), p(0.28, 0.20)), 0.08)
            stroke(line(p(0.62, 0.33), p(0.72, 0.20)), 0.08)
            stroke(line(p(0.33, 0.52), p(0.43, 0.56)), 0.075)
            stroke(line(p(0.67, 0.52), p(0.57, 0.56)), 0.075)
        case "抖音":
            // The note, with its cyan and red shadows.
            let note: (CGFloat) -> [NSBezierPath] = { d in
                let hook = NSBezierPath()
                hook.move(to: p(0.56 + d, 0.19 + d))
                hook.line(to: p(0.56 + d, 0.62 + d))
                let flag = NSBezierPath()
                flag.move(to: p(0.56 + d, 0.19 + d))
                flag.curve(to: p(0.76 + d, 0.38 + d), controlPoint1: p(0.60 + d, 0.31 + d), controlPoint2: p(0.68 + d, 0.37 + d))
                return [hook, flag, oval(0.44 + d, 0.63 + d, 0.12, 0.12)]
            }
            let cyan = NSColor(srgbRed: 0.145, green: 0.957, blue: 0.933, alpha: 1)
            let red = NSColor(srgbRed: 0.996, green: 0.173, blue: 0.333, alpha: 1)
            note(-0.03).forEach { stroke($0, 0.1, cyan) }
            note(0.03).forEach { stroke($0, 0.1, red) }
            note(0).forEach { stroke($0, 0.1) }
        case "TikTok":
            // Cool cyan-accented note shifted slightly when large to leave room for the TK corner badge.
            let ox: CGFloat = s >= 18 ? -0.05 : -0.02
            let oy: CGFloat = s >= 18 ? 0.04 : 0.02
            let note: (CGFloat) -> [NSBezierPath] = { d in
                let hook = NSBezierPath()
                hook.move(to: p(0.56 + ox + d, 0.19 + oy + d))
                hook.line(to: p(0.56 + ox + d, 0.62 + oy + d))
                let flag = NSBezierPath()
                flag.move(to: p(0.56 + ox + d, 0.19 + oy + d))
                flag.curve(to: p(0.76 + ox + d, 0.38 + oy + d),
                           controlPoint1: p(0.60 + ox + d, 0.31 + oy + d),
                           controlPoint2: p(0.68 + ox + d, 0.37 + oy + d))
                return [hook, flag, oval(0.44 + ox + d, 0.63 + oy + d, 0.12, 0.12)]
            }
            let cyan = NSColor(srgbRed: 0.145, green: 0.957, blue: 0.933, alpha: 1)
            let red = NSColor(srgbRed: 0.996, green: 0.173, blue: 0.333, alpha: 1)
            note(-0.03).forEach { stroke($0, 0.095, cyan) }
            note(0.03).forEach { stroke($0, 0.095, red) }
            note(0).forEach { stroke($0, 0.095) }
            if s >= 18 {
                let ink = NSColor(srgbRed: 0.051, green: 0.106, blue: 0.118, alpha: 1)
                let font = NSFont.systemFont(ofSize: s * 0.22, weight: .heavy)
                let badgeText = NSAttributedString(string: "TK", attributes: [.font: font, .foregroundColor: ink, .kern: -s * 0.01])
                let textSize = badgeText.size()
                let padX = s * 0.07
                let padY = s * 0.03
                let pillW = textSize.width + padX * 2
                let pillH = textSize.height + padY * 2
                let pillRect = NSRect(x: rect.maxX - pillW - s * 0.09, y: rect.minY + s * 0.09, width: pillW, height: pillH)
                let pill = NSBezierPath(roundedRect: pillRect, xRadius: pillH * 0.35, yRadius: pillH * 0.35)
                cyan.setFill()
                pill.fill()
                badgeText.draw(at: NSPoint(x: pillRect.minX + padX, y: pillRect.minY + padY))
            } else {
                let cutout = NSColor(srgbRed: 0.051, green: 0.106, blue: 0.118, alpha: 1)
                let dot = oval(0.79, 0.21, 0.13, 0.13)
                cyan.setFill()
                dot.fill()
                stroke(dot, 0.05, cutout)
            }
        case "小红书":
            let font = NSFont.systemFont(ofSize: s * 0.27, weight: .heavy)
            let text = NSAttributedString(string: "小红书", attributes: [.font: font, .foregroundColor: white, .kern: -s * 0.01])
            let size = text.size()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        case "YouTube":
            let play = NSBezierPath()
            play.move(to: p(0.40, 0.31))
            play.line(to: p(0.71, 0.50))
            play.line(to: p(0.40, 0.69))
            play.close()
            white.setFill()
            play.fill()
        case "视频号":
            // The bow: two loops meeting in the middle.
            let bow = NSBezierPath()
            bow.move(to: p(0.50, 0.54))
            bow.curve(to: p(0.17, 0.48), controlPoint1: p(0.40, 0.30), controlPoint2: p(0.17, 0.28))
            bow.curve(to: p(0.50, 0.54), controlPoint1: p(0.17, 0.70), controlPoint2: p(0.42, 0.70))
            bow.curve(to: p(0.83, 0.48), controlPoint1: p(0.58, 0.38), controlPoint2: p(0.83, 0.28))
            bow.curve(to: p(0.50, 0.54), controlPoint1: p(0.83, 0.70), controlPoint2: p(0.60, 0.72))
            stroke(bow, 0.085)
        case "公众号":
            // Two speech bubbles, the smaller one in front.
            let green = background(name).interpolatedColor(atLocation: 0.5)
            white.setFill()
            oval(0.42, 0.42, 0.27, 0.22).fill()
            let small = oval(0.63, 0.62, 0.22, 0.18)
            small.fill()
            stroke(small, 0.045, green)
            green.setFill()
            [oval(0.33, 0.37, 0.035, 0.035), oval(0.51, 0.37, 0.035, 0.035),
             oval(0.56, 0.60, 0.03, 0.03), oval(0.70, 0.60, 0.03, 0.03)].forEach { $0.fill() }
        case "快手":
            // The camera: two reels on top, the body, the lens.
            stroke(oval(0.36, 0.33, 0.12, 0.12), 0.075)
            stroke(oval(0.63, 0.34, 0.09, 0.09), 0.075)
            stroke(NSBezierPath(roundedRect: NSRect(x: rect.minX + 0.20 * s, y: rect.minY + 0.53 * s, width: 0.44 * s, height: 0.27 * s),
                                xRadius: 0.07 * s, yRadius: 0.07 * s), 0.075)
            let lens = NSBezierPath()
            lens.move(to: p(0.70, 0.66))
            lens.line(to: p(0.82, 0.57))
            lens.line(to: p(0.82, 0.76))
            lens.close()
            white.setFill()
            lens.fill()
        case "X":
            stroke(line(p(0.73, 0.24), p(0.27, 0.76)), 0.06, cap: .butt)
            stroke(line(p(0.29, 0.24), p(0.71, 0.76)), 0.14, cap: .butt)
        case "Instagram":
            stroke(NSBezierPath(roundedRect: rect.insetBy(dx: 0.22 * s, dy: 0.22 * s), xRadius: 0.16 * s, yRadius: 0.16 * s), 0.07)
            stroke(oval(0.5, 0.5, 0.13, 0.13), 0.07)
            white.setFill()
            oval(0.655, 0.345, 0.04, 0.04).fill()
        default:
            let font = NSFont.systemFont(ofSize: s * 0.55, weight: .bold)
            let text = NSAttributedString(string: String(name.prefix(1)), attributes: [.font: font, .foregroundColor: white])
            let size = text.size()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        }
    }

    private static func background(_ name: String) -> NSGradient {
        func rgb(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        func solid(_ hex: UInt32) -> NSGradient { NSGradient(starting: rgb(hex), ending: rgb(hex))! }
        switch name {
        case "B站": return solid(0x00AEEC)
        case "抖音": return solid(0x161823)
        case "TikTok": return NSGradient(starting: rgb(0x0D1B1E), ending: rgb(0x161823))!
        case "小红书": return solid(0xFF2442)
        case "YouTube": return solid(0xFF0000)
        case "视频号": return solid(0xFA9D3B)
        case "公众号": return solid(0x07C160)
        case "快手": return solid(0xFF4906)
        case "X": return solid(0x000000)
        case "Instagram":
            return NSGradient(colors: [rgb(0xFEDA75), rgb(0xFA7E1E), rgb(0xD62976), rgb(0x962FBF), rgb(0x4F5BD5)])!
        default: return solid(0x8E8E93)
        }
    }
}
