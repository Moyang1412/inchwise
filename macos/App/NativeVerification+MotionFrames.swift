import AppKit
import Metal
import QuartzCore

/// `--dump-motion-frames DIR`: the vector animations as contact sheets (one row per drawing, one column per moment),
/// light and dark, for checking them by eye. Each moment is composited by Core Animation itself (`CARenderer` into a
/// Metal texture, at that animation time), so what's drawn is what the screen shows.
extension NativeVerification {
    @MainActor
    static func dumpMotionFrames(to directory: URL) -> Int32 {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let moments: [CFTimeInterval] = [0.05, 0.2, 0.4, 0.6, 0.9, 1.3, 2.0, 2.6]
        let arts: [LineArtView.Art] = [.review, .works, .day, .fetching, .allDone]
        let cell = CGSize(width: 150, height: 108)
        for dark in [false, true] {
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            var rows: [[CGImage]] = []
            for art in arts {
                let view = LineArtView(art, tint: ThemeTokens.brandCoral, size: CGSize(width: 140, height: 100))
                rows.append(frames(of: view, appearance: appearance, size: cell, moments: moments) { _ in view.play() })
            }
            for mode in [WorkspaceMode.inbox, .schedule, .insights, .accounts] {
                let icon = NSImageView(image: BrandGlyphs.tile(for: mode, size: 66))
                icon.frame = NSRect(x: 0, y: 0, width: 66, height: 66)
                rows.append(frames(of: icon, appearance: appearance, size: cell, moments: moments) { _ in
                    BrandGlyphs.animate(mode, over: icon)
                })
            }
            // Confetti from the middle of a wider cell.
            let stage = NSView(frame: NSRect(x: 0, y: 0, width: cell.width, height: cell.height))
            stage.wantsLayer = true
            rows.append(frames(of: stage, appearance: appearance, size: cell, moments: moments) { view in
                guard let layer = view.layer else { return }
                Motion.confetti(at: CGPoint(x: cell.width / 2, y: 20), in: layer, up: 1, pieces: 22, spread: 0.6)
            })
            guard let sheet = contactSheet(rows, cell: cell, dark: dark) else { return 1 }
            let url = directory.appendingPathComponent(dark ? "motion-dark.png" : "motion-light.png")
            guard let data = NSBitmapImageRep(cgImage: sheet).representation(using: .png, properties: [:]),
                  (try? data.write(to: url)) != nil else { return 1 }
            print("motion frames: \(url.path)")
        }
        return 0
    }

    @MainActor
    private static func frames(of view: NSView, appearance: NSAppearance?, size: CGSize, moments: [CFTimeInterval],
                               start: (NSView) -> Void) -> [CGImage] {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return [] }
        let scale: CGFloat = 2
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return [] }

        // Off-window: the root layer of a CARenderer can't have a superlayer.
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.appearance = appearance
        container.wantsLayer = true
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame.origin = CGPoint(x: (size.width - view.frame.width) / 2, y: (size.height - view.frame.height) / 2)
        container.addSubview(view)
        container.layoutSubtreeIfNeeded()
        view.layoutSubtreeIfNeeded()
        guard let root = container.layer else { return [] }
        // Outside a window AppKit attaches a subview's layer lazily; the frames need it now.
        if let layer = view.layer, layer.superlayer == nil {
            root.addSublayer(layer)
            layer.frame = view.frame
        }
        root.sublayerTransform = CATransform3DMakeScale(scale, scale, 1)
        // An opaque backdrop, so each frame replaces the last instead of piling translucent strokes onto it.
        let dark = appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let backdrop = CALayer()
        backdrop.frame = CGRect(origin: .zero, size: size)
        backdrop.backgroundColor = dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 0.97, alpha: 1)
        backdrop.zPosition = -1
        root.insertSublayer(backdrop, at: 0)
        root.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        renderer.layer = root
        renderer.bounds = root.frame
        let begin = CACurrentMediaTime()
        start(view)
        CATransaction.flush()
        var images: [CGImage] = []
        for moment in moments {
            renderer.beginFrame(atTime: begin + moment, timeStamp: nil)
            renderer.addUpdate(renderer.bounds)
            renderer.render()
            renderer.endFrame()
            let sync = queue.makeCommandBuffer()
            sync?.commit()
            sync?.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            // The texture's first row is the layer's bottom edge; an image's first row is its top.
            var upright = [UInt8](repeating: 0, count: bytes.count)
            for row in 0..<height {
                upright.replaceSubrange(row * width * 4..<(row + 1) * width * 4,
                                        with: bytes[(height - 1 - row) * width * 4..<(height - row) * width * 4])
            }
            bytes = upright
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            guard let provider = CGDataProvider(data: Data(bytes) as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: provider, decode: nil,
                                      shouldInterpolate: false, intent: .defaultIntent) else { continue }
            images.append(image)
        }
        return images
    }

    private static func contactSheet(_ rows: [[CGImage]], cell: CGSize, dark: Bool) -> CGImage? {
        let scale: CGFloat = 2
        let columns = rows.map(\.count).max() ?? 0
        let width = Int(cell.width * scale) * columns, height = Int(cell.height * scale) * rows.count
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 0.97, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (r, row) in rows.enumerated() {
            for (c, image) in row.enumerated() {
                let rect = CGRect(x: CGFloat(c) * cell.width * scale, y: CGFloat(rows.count - 1 - r) * cell.height * scale,
                                  width: cell.width * scale, height: cell.height * scale)
                context.draw(image, in: rect)
                context.setStrokeColor(CGColor(gray: 0.5, alpha: 0.25))
                context.stroke(rect)
            }
        }
        return context.makeImage()
    }
}
