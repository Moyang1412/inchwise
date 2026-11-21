import AppKit

extension AppDelegate {
    /// Every platform shows its own tile (its colour at the edge), names in any spelling map to the same tile, and the
    /// platform label leaves room for it.
    @MainActor
    static func checkPlatformLogos() -> String? {
        func edgeColour(_ platform: String) -> NSColor? {
            let image = PlatformLogo.image(for: platform, size: 40)
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(x: 0, y: 0, width: 40, height: 40))
            NSGraphicsContext.restoreGraphicsState()
            return rep.colorAt(x: 3, y: 20)?.usingColorSpace(.sRGB)
        }
        let expected: [(String, CGFloat, CGFloat, CGFloat)] = [("B站", 0, 0.68, 0.93), ("YouTube", 1, 0, 0), ("小红书", 1, 0.14, 0.26),
                                                                ("抖音", 0.09, 0.09, 0.14), ("视频号", 0.98, 0.62, 0.23), ("公众号", 0.03, 0.76, 0.38)]
        for (platform, r, g, b) in expected {
            guard let c = edgeColour(platform), abs(c.redComponent - r) < 0.06, abs(c.greenComponent - g) < 0.06, abs(c.blueComponent - b) < 0.06 else {
                return "platform-logos: \(platform) tile is not its own colour (\(String(describing: edgeColour(platform))))"
            }
        }
        guard PlatformLogo.image(for: "bilibili") === PlatformLogo.image(for: "B站"),
              PlatformLogo.image(for: "xhs", size: 14).accessibilityDescription == "小红书",
              PlatformLogo.image(for: "未知平台", size: .nan).size.width == 14 else {
            return "platform-logos: spellings or odd sizes don't land on the right tile"
        }
        let label = StatusDotLabel.platform("抖音")
        guard label.label.stringValue == "抖音", label.intrinsicContentSize.width >= 14 + label.label.intrinsicContentSize.width else {
            return "platform-logos: the platform label has no room for its icon"
        }
        return nil
    }
}
