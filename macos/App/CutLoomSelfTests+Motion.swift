import AppKit

extension AppDelegate {
    /// The small motions: a count rolls only when it changed and ends on the exact value; the refresh glyph turns,
    /// checks and steps aside; the page dots are really drawn; a 复盘 check draws itself only when asked.
    @MainActor
    static func verifyMotionDetails() -> String? {
        func pump(until done: () -> Bool, seconds: Double) {
            let end = Date().addingTimeInterval(seconds)
            while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        let key = "selftest.\(UUID().uuidString)"
        let first = NSTextField(labelWithString: "")
        CountRoll.run(first, key: key, to: 1_000) { PanelUI.formatMetricNumber($0) }
        guard first.stringValue == "1,000", CountRoll.shownValue(key) == 1_000 else { return "motion: a first count should just show" }
        let second = NSTextField(labelWithString: "")
        CountRoll.run(second, key: key, to: 1_300) { PanelUI.formatMetricNumber($0) }
        if !Motion.reduced, second.stringValue != "1,000" { return "motion: a changed count should start from the last one (\(second.stringValue))" }
        pump(until: { second.stringValue == "1,300" }, seconds: 1.5)
        guard second.stringValue == "1,300" else { return "motion: a rolling count should end on its value (\(second.stringValue))" }
        let same = NSTextField(labelWithString: "")
        CountRoll.run(same, key: key, to: 1_300) { PanelUI.formatMetricNumber($0) }
        guard same.stringValue == "1,300" else { return "motion: an unchanged count should not roll" }

        // The glyph in a window: turning while a job runs; the worst result of overlapping jobs wins, with each problem
        // kept for the note; a check waits for a hidden page to show before stepping aside.
        let glyphWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        glyphWindow.isReleasedWhenClosed = false
        defer { glyphWindow.close() }
        let page = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 80))
        glyphWindow.contentView?.addSubview(page)
        let glyph = MotionGlyphView()
        page.addSubview(glyph)
        glyphWindow.contentView?.layoutSubtreeIfNeeded()
        guard glyph.isHidden else { return "motion: an idle glyph should be hidden" }
        glyph.begin("tikhub")
        glyph.begin("browser")
        guard !glyph.isHidden, glyph.state == .working, Motion.reduced || glyph.isTurningForTest else { return "motion: a working glyph should turn" }
        glyph.finish("tikhub", .problem, problem: "TikHub 没取到")
        guard glyph.state == .working, glyph.problemText == "TikHub 没取到" else { return "motion: one job ending leaves the other turning" }
        glyph.finish("browser", .done)
        guard glyph.state == .problem, glyph.hasMarkForTest, glyph.problemText == "TikHub 没取到" else {
            return "motion: a failure must not be hidden by the other refresh succeeding (\(glyph.state))"
        }
        glyph.begin("browser")
        guard glyph.problemText == nil else { return "motion: a new round of refreshing starts without old problems" }
        page.isHidden = true
        glyph.finish("browser", .done)
        pump(until: { false }, seconds: 2.3)
        guard glyph.state == .done else { return "motion: a check finished on a hidden page should wait to be seen" }
        page.isHidden = false
        pump(until: { glyph.state == .idle }, seconds: 3)
        guard glyph.state == .idle, glyph.isHidden else { return "motion: a finished glyph should step aside once seen" }

        // The dot field: a dot centre is tinted against the gap beside it (a silent drawing failure shows nothing).
        let backdrop = PageBackdropView(frame: NSRect(x: 0, y: 0, width: 160, height: 120))
        backdrop.appearance = NSAppearance(named: .darkAqua)
        guard let rep = backdrop.bitmapImageRepForCachingDisplay(in: backdrop.bounds) else { return "motion: backdrop bitmap" }
        backdrop.cacheDisplay(in: backdrop.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / backdrop.bounds.width
        let step = PageBackdropView.dotStep
        func brightness(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB).map { $0.redComponent + $0.greenComponent + $0.blueComponent } ?? 0
        }
        guard brightness(step * 2.5, step / 2) - brightness(step * 3, step / 2) > 0.02 else {
            return "motion: the page dots were not drawn"
        }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let mark = ReviewStatusMark(reviewed: false)
        window.contentView?.addSubview(mark)
        window.contentView?.layoutSubtreeIfNeeded()
        mark.celebrate()
        guard !mark.isDrawingCheckForTest else { return "motion: an unreviewed mark has no check to draw" }
        mark.reviewed = true
        mark.celebrate()
        guard Motion.reduced || mark.isDrawingCheckForTest else { return "motion: a just-reviewed mark should draw its check" }
        print("motion-details: PASS (count roll, refresh glyph, page dots, review check)")
        return nil
    }
}
