import AppKit

struct ScriptTiming {
    struct Mark {
        let seconds: Int
        let characterOffset: Int

        var label: String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
    }

    let characterCount: Int
    let hookRange: NSRange?
    let timeMarks: [Mark]
    /// UTF-16 offset just after the character read at `targetSeconds`; nil when the script is shorter.
    let targetOffset: Int?
    let targetSeconds: Int?

    init(text: String, wordsPerMinute: Int, targetSeconds: Int? = nil) {
        let rate = max(1, wordsPerMinute)
        let hookCharacterCount = rate / 12
        var count = 0
        var offset = 0
        var hookStart: Int?
        var hookEnd = 0
        var marks: [Mark] = []
        let targetCharacters = targetSeconds.map { $0 * rate / 60 } ?? Int.max
        var target: Int?
        for character in text {
            let end = offset + character.utf16.count
            if !character.isWhitespace {
                count += 1
                if count <= hookCharacterCount {
                    if hookStart == nil { hookStart = offset }
                    hookEnd = end
                }
                if target == nil, count >= targetCharacters { target = end }
                while count * 4 >= (marks.count + 1) * rate {
                    marks.append(Mark(seconds: (marks.count + 1) * 15, characterOffset: offset))
                }
            }
            offset = end
        }
        characterCount = count
        hookRange = hookStart.map { NSRange(location: $0, length: hookEnd - $0) }
        timeMarks = marks
        targetOffset = target
        self.targetSeconds = targetSeconds
    }
}

final class StudioScriptTextView: NSTextView {
    var showsTimeMarks = true { didSet { needsDisplay = true } }
    /// 时长目标 in seconds; a dashed line is drawn under the line where reading reaches it.
    var durationTarget: Int? { didSet { if durationTarget != oldValue { timedInput = nil } } }
    var onCompositionEnd: (() -> Void)?
    private var timedInput: (text: String, wordsPerMinute: Int)?
    private(set) var timing: ScriptTiming?

    static let timeMarkInset: CGFloat = 32
    static let typewriterDefaultsKey = "CutLoom.editor.typewriterScrolling"
    /// Typewriter scrolling in 专注写作 (default on; 「显示」menu toggles it).
    static var typewriterPreferred: Bool {
        get { UserDefaults.standard.object(forKey: typewriterDefaultsKey) == nil ? true : UserDefaults.standard.bool(forKey: typewriterDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: typewriterDefaultsKey) }
    }

    /// iA Writer-style focus: every paragraph but the current one drops to the secondary text colour.
    var dimsInactiveParagraphs = false { didSet { if oldValue != dimsInactiveParagraphs { focusedParagraph = nil; updateParagraphFocus() } } }
    /// Keeps the caret line at ~40 % of the visible height while writing.
    var typewriterScrolling = false {
        didSet {
            guard oldValue != typewriterScrolling else { return }
            updateTypewriterInsets()
            if typewriterScrolling { centerCaretLine(animated: false) }
        }
    }
    private var focusedParagraph: NSRange?
    private var hasParagraphDimming = false
    private var savedAutomaticInsets: Bool?
    /// The first 5 seconds sit on a warm wash — the part that decides whether anyone stays.
    private static let hookHighlight = NSColor(name: nil) { appearance in
        NSColor.systemOrange.withAlphaComponent(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.20 : 0.13)
    }

    static func makeEditor() -> (NSScrollView, StudioScriptTextView) {
        // TextKit 1 supplies display-only attributes and the line fragments for the gutter.
        let editor = StudioScriptTextView(usingTextLayoutManager: false)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.textColor = .labelColor
        editor.insertionPointColor = .controlAccentColor
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: timeMarkInset, height: 12)
        editor.textContainer?.lineFragmentPadding = 0
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        let scroll = ThemedScrollView()
        PanelUI.configureScrollView(scroll)
        scroll.documentView = editor
        return (scroll, editor)
    }

    override var string: String {
        get { super.string }
        set {
            timedInput = nil
            super.string = newValue
        }
    }

    override func unmarkText() {
        super.unmarkText()
        onCompositionEnd?()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !stillSelecting else { return }
        updateParagraphFocus()
        if typewriterScrolling { centerCaretLine(animated: true) }
    }

    override func didChangeText() {
        super.didChangeText()
        focusedParagraph = nil
        updateParagraphFocus()
        if typewriterScrolling { centerCaretLine(animated: false) }
    }

    /// After the whole body is replaced (item switch / external reload) the cached paragraph is meaningless.
    func invalidateParagraphFocus() {
        focusedParagraph = nil
        updateParagraphFocus()
    }

    /// Test hook: whether the character at `index` currently carries the dimmed colour.
    func isDimmedForTest(at index: Int) -> Bool {
        guard let manager = layoutManager, index < (textStorage?.length ?? 0) else { return false }
        return manager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) != nil
    }

    func updateParagraphFocus() {
        guard let manager = layoutManager, let storage = textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)
        guard dimsInactiveParagraphs, full.length > 0 else {
            if hasParagraphDimming {
                manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
                hasParagraphDimming = false
            }
            focusedParagraph = nil
            return
        }
        let caret = min(selectedRange().location, storage.length)
        let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: caret, length: 0))
        guard paragraph != focusedParagraph else { return }
        focusedParagraph = paragraph
        manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        manager.addTemporaryAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, forCharacterRange: full)
        if paragraph.length > 0 { manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: paragraph) }
        hasParagraphDimming = true
    }

    /// Room below the last line so even the end of the script can sit at the typewriter line.
    private func updateTypewriterInsets() {
        guard let scroll = enclosingScrollView else { return }
        if typewriterScrolling {
            if savedAutomaticInsets == nil { savedAutomaticInsets = scroll.automaticallyAdjustsContentInsets }
            scroll.automaticallyAdjustsContentInsets = false
            let bottom = (scroll.contentView.bounds.height * 0.55).rounded()
            if scroll.contentInsets.bottom != bottom { scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0) }
        } else if let saved = savedAutomaticInsets {
            scroll.contentInsets = NSEdgeInsetsZero
            scroll.automaticallyAdjustsContentInsets = saved
            savedAutomaticInsets = nil
        }
    }

    func centerCaretLine(animated: Bool) {
        guard let scroll = enclosingScrollView, let manager = layoutManager, let container = textContainer,
              let length = textStorage?.length, !hasMarkedText() else { return }
        updateTypewriterInsets()
        let caret = min(selectedRange().location, length)
        var line: NSRect
        if caret == length, !manager.extraLineFragmentRect.isEmpty {
            line = manager.extraLineFragmentRect
        } else if manager.numberOfGlyphs > 0 {
            let glyph = min(manager.glyphIndexForCharacter(at: caret), manager.numberOfGlyphs - 1)
            line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        } else {
            return
        }
        _ = container
        line = line.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        let clip = scroll.contentView
        var target = clip.bounds
        target.origin.y = line.midY - clip.bounds.height * 0.4
        target = clip.constrainBoundsRect(target)
        let distance = abs(target.origin.y - clip.bounds.origin.y)
        guard distance >= 1 else { return }
        let duration = Motion.duration(Motion.hoverOut)
        if animated, duration > 0, distance < clip.bounds.height {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.allowsImplicitAnimation = true
                clip.animator().setBoundsOrigin(target.origin)
            } completionHandler: {
                scroll.reflectScrolledClipView(clip)
            }
        } else {
            clip.setBoundsOrigin(target.origin)
            scroll.reflectScrolledClipView(clip)
        }
    }

    @discardableResult
    func refreshTiming(wordsPerMinute: Int) -> ScriptTiming? {
        guard !hasMarkedText() else { return nil }
        let text = string
        if let timedInput, timedInput.text == text, timedInput.wordsPerMinute == wordsPerMinute {
            return timing
        }
        let result = ScriptTiming(text: text, wordsPerMinute: wordsPerMinute, targetSeconds: durationTarget)
        timedInput = (text, wordsPerMinute)
        timing = result

        if let manager = layoutManager, let length = textStorage?.length, length > 0 {
            manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
            if let range = result.hookRange {
                manager.addTemporaryAttribute(.backgroundColor, value: Self.hookHighlight, forCharacterRange: range)
            }
        }
        needsDisplay = true
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        // Restore the drawing state before painting outside the glyph area.
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        drawTargetLine(in: dirtyRect)
        guard showsTimeMarks, let marks = timing?.timeMarks, !marks.isEmpty,
              let manager = layoutManager, let container = textContainer else { return }

        let origin = textContainerOrigin
        let visibleLines = NSRect(x: 0, y: dirtyRect.minY - origin.y, width: container.containerSize.width, height: dirtyRect.height)
        let glyphs = manager.glyphRange(forBoundingRectWithoutAdditionalLayout: visibleLines, in: container)
        guard glyphs.length > 0 else { return }
        let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var lastLine = NSRect.null
        var labels: [String] = []
        for mark in marks.drop(while: { $0.characterOffset < characters.location })
            .prefix(while: { $0.characterOffset < NSMaxRange(characters) }) {
            let glyph = manager.glyphIndexForCharacter(at: mark.characterOffset)
            let line = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
                .offsetBy(dx: origin.x, dy: origin.y)
            if line.minY != lastLine.minY {
                drawTimeMarks(labels, beside: lastLine, before: origin.x)
                labels.removeAll(keepingCapacity: true)
                lastLine = line
            }
            labels.append(mark.label)
        }
        drawTimeMarks(labels, beside: lastLine, before: origin.x)
    }

    /// Test hook: the y of the dashed target line, or nil when none is drawn.
    func targetLineYForTest() -> CGFloat? { targetLineRect()?.midY }

    private func targetLineRect() -> NSRect? {
        guard let timing, let offset = timing.targetOffset, let manager = layoutManager, let container = textContainer,
              let length = textStorage?.length, offset > 0, offset < length else { return nil }
        let glyph = manager.glyphIndexForCharacter(at: offset - 1)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        return NSRect(x: textContainerOrigin.x, y: line.maxY - 0.5, width: container.containerSize.width, height: 1)
    }

    private func drawTargetLine(in dirtyRect: NSRect) {
        guard let rect = targetLineRect(), let seconds = timing?.targetSeconds,
              dirtyRect.intersects(rect.insetBy(dx: -textContainerOrigin.x, dy: -8)) else { return }
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.midY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.midY))
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.lineWidth = 1
        NSColor.systemOrange.withAlphaComponent(0.7).setStroke()
        path.stroke()
        let label = String(format: "%d:%02d", seconds / 60, seconds % 60) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.systemOrange,
        ]
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: max(0, rect.minX - size.width - 4), y: rect.midY - size.height / 2), withAttributes: attributes)
    }

    private func drawTimeMarks(_ labels: [String], beside line: NSRect, before textX: CGFloat) {
        guard !labels.isEmpty else { return }
        let fontSize = min(11, max(7, line.height / CGFloat(labels.count) - 1))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        let lineHeight = (labels[0] as NSString).size(withAttributes: attributes).height
        var y = line.midY - lineHeight * CGFloat(labels.count) / 2
        for label in labels {
            let string = label as NSString
            let x = max(0, textX - string.size(withAttributes: attributes).width - 4)
            string.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
            y += lineHeight
        }
    }
}
