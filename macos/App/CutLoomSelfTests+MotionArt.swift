import AppKit

/// The drawn motion: line drawings build their pieces and keep one moving after they draw, a sidebar tile's animated
/// copy sits over it and goes away, confetti lands above the window's content and clears itself, a month turn is a
/// push, and the capsule buttons keep their title for VoiceOver.
extension AppDelegate {
    @MainActor
    static func verifyMotionArt() -> String? {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSView(frame: window.contentLayoutRect)
        content.wantsLayer = true
        window.contentView = content
        defer { window.close() }

        for art in [LineArtView.Art.review, .works, .day, .fetching, .allDone] {
            let view = LineArtView(art, tint: .systemPink, size: CGSize(width: 112, height: 80))
            content.addSubview(view)
            view.play()
            guard view.pieceCountForTest >= 4 else { return "motion-art: \(art) has \(view.pieceCountForTest) pieces" }
            guard Motion.reduced || view.isIdlingForTest else { return "motion-art: \(art) doesn't keep moving after it draws" }
            view.isHidden = true
            guard !view.isIdlingForTest else { return "motion-art: \(art) keeps moving while hidden" }
            view.isHidden = false
            guard Motion.reduced || view.isIdlingForTest else { return "motion-art: \(art) doesn't move again when shown" }
            view.removeFromSuperview()
            guard !view.isIdlingForTest else { return "motion-art: \(art) keeps moving out of the window" }
        }
        let switching = LineArtView(.works, tint: .systemPink)
        switching.art = .fetching
        guard switching.pieceCountForTest > 20 else { return "motion-art: changing the drawing didn't rebuild it" }

        let icon = NSImageView(image: BrandGlyphs.tile(for: .schedule, size: 22))
        icon.frame = NSRect(x: 10, y: 10, width: 22, height: 22)
        content.addSubview(icon)
        BrandGlyphs.animate(.schedule, over: icon)
        let overlays = icon.layer?.sublayers?.filter { $0.name == "glyph.motion" }.count ?? 0
        guard overlays == (Motion.reduced ? 0 : 1) else { return "motion-art: tile overlay count \(overlays)" }
        BrandGlyphs.animate(.schedule, over: icon)
        guard (icon.layer?.sublayers?.filter { $0.name == "glyph.motion" }.count ?? 0) <= 1 else { return "motion-art: tile overlays pile up" }
        guard BrandGlyphs.parts(for: .inbox).count == 9, BrandGlyphs.parts(for: .accounts).count == 3 else { return "motion-art: glyph parts" }

        let button = PanelUI.makePillButton("刷新作品", symbol: "arrow.clockwise", target: content, action: #selector(NSView.layout))
        guard button.title == "刷新作品", button.accessibilityLabel() == "刷新作品", button.intrinsicContentSize.width > 60 else {
            return "motion-art: pill button title or size"
        }
        button.title = "正在刷新…"
        guard button.accessibilityLabel() == "正在刷新…" else { return "motion-art: pill button title doesn't follow" }

        let grid = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        content.addSubview(grid)
        Motion.pageTurn(grid, forward: true)
        guard let turn = (grid.layer?.animation(forKey: kCATransition) ?? grid.layer?.animation(forKey: "motion.pageTurn")) as? CATransition,
              Motion.reduced ? turn.type == .fade : (turn.type == .push && turn.subtype == .fromRight) else { return "motion-art: month turn" }

        // Not in a window, or in one nobody can see (this one was never put on screen): no confetti.
        Motion.confetti(from: button, pieces: 10)
        content.addSubview(button)
        content.layoutSubtreeIfNeeded()
        let before = content.layer?.sublayers?.count ?? 0
        Motion.confetti(from: button, pieces: 10)
        guard !Motion.canCelebrate(button), (content.layer?.sublayers?.count ?? 0) == before else { return "motion-art: confetti for an unseen window" }
        // The burst itself: one layer above the content holding every piece, each flying for about a second.
        guard let host = content.layer else { return "motion-art: no content layer" }
        Motion.confetti(at: CGPoint(x: 100, y: 100), in: host, up: 1, pieces: 10, spread: 1)
        guard let burst = host.sublayers?.last, host.sublayers?.count == before + 1, burst.sublayers?.count == 10,
              let flight = burst.sublayers?.first?.animation(forKey: "confetti"), (0.8...1.3).contains(flight.duration),
              flight.isRemovedOnCompletion else { return "motion-art: confetti not drawn" }
        print("motion-art: PASS (five drawings that rest when unseen, tile redraw, capsule button, month turn, confetti only where seen)")
        return nil
    }
}
