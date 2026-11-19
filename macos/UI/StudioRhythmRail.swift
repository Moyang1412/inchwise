import AppKit

/// One spoken paragraph of the script, timed at the item's reading speed.
struct ScriptBeat: Equatable {
    let range: NSRange      // UTF-16 range of the paragraph in the script
    let preview: String
    let start: Double       // seconds from the top
    let seconds: Double

    static let longSeconds: Double = 20

    /// Non-empty lines are beats; characters are counted the way `ScriptTiming` counts them (non-whitespace).
    static func beats(in text: String, wordsPerMinute: Int) -> [ScriptBeat] {
        let rate = Double(max(1, wordsPerMinute)) / 60
        let ns = text as NSString
        var beats: [ScriptBeat] = []
        var elapsed = 0.0
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs]) { line, range, _, _ in
            guard let line else { return }
            let count = line.reduce(0) { $1.isWhitespace ? $0 : $0 + 1 }
            guard count > 0 else { return }
            let seconds = Double(count) / rate
            let preview = line.trimmingCharacters(in: .whitespaces)
            beats.append(ScriptBeat(range: range, preview: preview, start: elapsed, seconds: seconds))
            elapsed += seconds
        }
        return beats
    }
}

/// The 节奏 checklist: four things a short-video editor checks before shooting.
struct RhythmCheck: Equatable {
    enum State: Equatable { case ok, warn, todo }
    let id: String
    let state: State
    let title: String
    let detail: String

    static func evaluate(text: String, wordsPerMinute: Int, targetSeconds: Int?, beats: [ScriptBeat]) -> [RhythmCheck] {
        let rate = Double(max(1, wordsPerMinute)) / 60
        let total = Int(ceil(beats.reduce(0) { $0 + $1.seconds }))
        let firstLine = NativeVerification.extractFirstSpokenSentence(from: text)
        let firstSentence = Self.firstSentence(of: firstLine)
        var checks: [RhythmCheck] = []

        if firstSentence.isEmpty {
            checks.append(.init(id: "hook", state: .todo, title: "第一句 5 秒内说完", detail: "还没写开头"))
        } else {
            let chars = NativeVerification.spokenCharCount(firstSentence)
            let seconds = Double(chars) / rate
            let limit = Int(rate * 5)
            let time = seconds < 10 ? String(format: "%.1f", seconds).replacingOccurrences(of: ".0", with: "") : "\(Int(seconds.rounded()))"
            checks.append(seconds <= 5
                ? .init(id: "hook", state: .ok, title: "第一句 5 秒内说完", detail: "第一句 \(chars) 字 · 约 \(time) 秒")
                : .init(id: "hook", state: .warn, title: "第一句 5 秒内说完", detail: "第一句 \(chars) 字 · 约 \(time) 秒，砍到 \(limit) 字以内"))
        }

        if firstLine.isEmpty {
            checks.append(.init(id: "cliche", state: .todo, title: "开头不寒暄", detail: "还没写开头"))
        } else if let hit = NativeVerification.clichéOpeners.first(where: { firstLine.contains($0) }) {
            checks.append(.init(id: "cliche", state: .warn, title: "开头不寒暄", detail: "开头是「\(hit)」，直接说结论"))
        } else {
            checks.append(.init(id: "cliche", state: .ok, title: "开头不寒暄", detail: "没有「大家好我是」这类开场"))
        }

        if beats.isEmpty {
            checks.append(.init(id: "beats", state: .todo, title: "段落不拖", detail: "还没有正文"))
        } else if let index = beats.firstIndex(where: { $0.seconds > ScriptBeat.longSeconds }) {
            let seconds = Int(beats[index].seconds.rounded())
            checks.append(.init(id: "beats", state: .warn, title: "段落不拖", detail: "第 \(index + 1) 段约 \(seconds) 秒，可以拆成两段"))
        } else {
            checks.append(.init(id: "beats", state: .ok, title: "段落不拖", detail: "每段都在 \(Int(ScriptBeat.longSeconds)) 秒内"))
        }

        if let target = targetSeconds {
            checks.append(total > target
                ? .init(id: "duration", state: .warn, title: "时长", detail: "\(total) / \(target) 秒，多了 \(total - target) 秒")
                : .init(id: "duration", state: total == 0 ? .todo : .ok, title: "时长", detail: "\(total) / \(target) 秒"))
        } else {
            checks.append(.init(id: "duration", state: .todo, title: "时长", detail: "约 \(total) 秒 · 还没设目标"))
        }
        return checks
    }

    /// The opening sentence up to the first 。！？!? — what the viewer hears before deciding to stay.
    static func firstSentence(of line: String) -> String {
        let enders: Set<Character> = ["。", "！", "？", "!", "?", "…"]
        guard let end = line.firstIndex(where: { enders.contains($0) }) else { return line }
        return String(line[...end])
    }
}

/// 创作台 › 脚本 › right rail: a vertical timeline of beats sized by reading time, plus the checklist.
final class StudioRhythmRail: NSView {
    var onSelectBeat: ((ScriptBeat) -> Void)?
    var onSetTarget: ((NSButton) -> Void)?
    let timeline = BeatTimelineView()
    private let background = ThemedLayerView()
    private let totalLabel = NSTextField(labelWithString: "")
    private let checksStack = NSStackView()
    private(set) var checks: [RhythmCheck] = []
    private var input: (String, Int, Int?)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier("studio.rhythm")
        background.dynamicBackgroundProvider = { ThemeTokens.cardSurface }
        PanelUI.pinFill(background, inside: self)
        let hairline = ThemedLayerView()
        hairline.dynamicBackgroundProvider = { ThemeTokens.hairlineBorder }
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)

        totalLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        totalLabel.textColor = .secondaryLabelColor
        let title = PanelUI.makeSectionTitle("节奏")
        let header = NSStackView(views: [title, NSView(), totalLabel])
        header.alignment = .firstBaseline
        let hint = PanelUI.makeInlineCaption("每段按朗读时长排开，点一段跳过去", size: 11)
        hint.textColor = .tertiaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeline.onSelect = { [weak self] beat in self?.onSelectBeat?(beat) }
        timeline.setContentHuggingPriority(.init(1), for: .vertical)
        timeline.setContentCompressionResistancePriority(.init(1), for: .vertical)
        timeline.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true

        checksStack.orientation = .vertical
        checksStack.alignment = .leading
        checksStack.spacing = 10
        checksStack.identifier = NSUserInterfaceItemIdentifier("studio.rhythm.checks")

        let checksTitle = PanelUI.makeSectionTitle("拍之前看一眼", size: 12)
        checksTitle.textColor = .secondaryLabelColor
        let column = NSStackView(views: [header, hint, timeline, checksTitle, checksStack])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 6
        column.setCustomSpacing(12, after: hint)
        column.setCustomSpacing(18, after: timeline)
        column.setCustomSpacing(10, after: checksTitle)
        [header, hint, timeline, checksStack].forEach { $0.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true }
        PanelUI.pin(column, inside: self, insets: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        NSLayoutConstraint.activate([
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.widthAnchor.constraint(equalToConstant: 0.5),
        ])
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        setAccessibilityLabel("节奏")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(text: String, wordsPerMinute: Int, targetSeconds: Int?) {
        if let input, input.0 == text, input.1 == wordsPerMinute, input.2 == targetSeconds { return }
        input = (text, wordsPerMinute, targetSeconds)
        let beats = ScriptBeat.beats(in: text, wordsPerMinute: wordsPerMinute)
        timeline.beats = beats
        timeline.targetSeconds = targetSeconds.map(Double.init)
        let total = Int(ceil(beats.reduce(0) { $0 + $1.seconds }))
        totalLabel.stringValue = beats.isEmpty ? "" : StudioWorkspaceView.clock(total)
        let next = RhythmCheck.evaluate(text: text, wordsPerMinute: wordsPerMinute, targetSeconds: targetSeconds, beats: beats)
        guard next != checks else { return }
        checks = next
        checksStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for check in next { PanelUI.addFullWidthRow(makeCheckRow(check), to: checksStack) }
    }

    /// nil caret (editor not focused) clears the highlight.
    func highlight(caret: Int?) {
        let index = caret.flatMap { caret in timeline.beats.lastIndex(where: { $0.range.location <= caret }) }
        if timeline.currentIndex != index { timeline.currentIndex = index }
    }

    private func makeCheckRow(_ check: RhythmCheck) -> NSView {
        let symbol: String
        let tint: NSColor
        switch check.state {
        case .ok: symbol = "checkmark.circle.fill"; tint = .systemGreen
        case .warn: symbol = "exclamationmark.circle.fill"; tint = .systemOrange
        case .todo: symbol = "circle.dashed"; tint = .tertiaryLabelColor
        }
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        icon.contentTintColor = tint
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let title = NSTextField(labelWithString: check.title)
        title.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let detail = NSTextField(wrappingLabelWithString: check.detail)
        detail.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = check.state == .warn ? .labelColor : .secondaryLabelColor
        detail.maximumNumberOfLines = 2
        detail.preferredMaxLayoutWidth = 190
        let text = NSStackView(views: [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        var views: [NSView] = [icon, text]
        if check.id == "duration" {
            let button = PanelUI.makeInlineButton(check.state == .todo && !check.detail.contains("/") ? "设目标…" : "改…",
                                                  target: self, action: #selector(setTargetTapped(_:)))
            button.font = NSFont.systemFont(ofSize: 11)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            views += [NSView(), button]
        }
        let row = NSStackView(views: views)
        row.alignment = .firstBaseline
        row.spacing = 8
        row.identifier = NSUserInterfaceItemIdentifier("studio.rhythm.check.\(check.id)")
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.staticText)
        row.setAccessibilityLabel("\(check.title)：\(check.detail)")
        return row
    }

    @objc private func setTargetTapped(_ sender: NSButton) { onSetTarget?(sender) }
}

/// Blocks top-to-bottom, height ∝ seconds (min 18 pt so short lines stay clickable). The opening beat is warm,
/// the caret's beat is accent, beats over 20 秒 get an orange edge; a dashed line marks the duration target.
final class BeatTimelineView: NSView, NSViewToolTipOwner {
    var beats: [ScriptBeat] = [] { didSet { if beats != oldValue { refresh() } } }
    var targetSeconds: Double? { didSet { if targetSeconds != oldValue { refresh() } } }
    var currentIndex: Int? { didSet { needsDisplay = true } }
    var onSelect: ((ScriptBeat) -> Void)?
    private(set) var blockRects: [NSRect] = []

    private static let gutter: CGFloat = 34
    private static let gap: CGFloat = 3
    private static let minHeight: CGFloat = 18
    private static let maxPointsPerSecond: CGFloat = 7
    static let hookFill = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor.systemOrange.withAlphaComponent(dark ? 0.22 : 0.13)
    }

    override var isFlipped: Bool { true }

    private func refresh() {
        needsLayout = true
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        let total = Int(ceil(beats.reduce(0) { $0 + $1.seconds }))
        setAccessibilityLabel(beats.isEmpty ? "节奏：还没有正文" : "节奏：\(beats.count) 段，共 \(total) 秒")
    }

    override func layout() {
        super.layout()
        blockRects = Self.layoutBlocks(beats, target: targetSeconds, in: bounds)
        removeAllToolTips()
        for (index, rect) in blockRects.enumerated() { addToolTip(rect, owner: self, userData: UnsafeMutableRawPointer(bitPattern: index + 1)) }
    }

    static func layoutBlocks(_ beats: [ScriptBeat], target: Double?, in bounds: NSRect) -> [NSRect] {
        guard !beats.isEmpty else { return [] }
        let total = beats.reduce(0) { $0 + $1.seconds }
        let span = max(total, target ?? 0, 1)
        let available = max(0, bounds.height - gap * CGFloat(beats.count - 1) - 14)
        let perSecond = min(available / CGFloat(span), maxPointsPerSecond)   // a timeline, not a bar chart filling the rail
        var heights = beats.map { max(minHeight, CGFloat($0.seconds) * perSecond) }
        let sum = heights.reduce(0, +)
        if sum > available, sum > 0 {   // many short beats: squeeze, but keep each visible
            heights = heights.map { max(6, $0 * available / sum) }
        }
        var y = bounds.minY
        return heights.map { height in
            defer { y += height + gap }
            return NSRect(x: bounds.minX + gutter, y: y, width: max(0, bounds.width - gutter), height: height)
        }
    }

    /// y for a given second, following the (non-linear) block layout.
    private func y(at seconds: Double) -> CGFloat {
        guard let last = blockRects.last, let lastBeat = beats.last else { return bounds.minY }
        for (beat, rect) in zip(beats, blockRects) where seconds <= beat.start + beat.seconds {
            return rect.minY + CGFloat((seconds - beat.start) / max(beat.seconds, 0.01)) * rect.height
        }
        let total = lastBeat.start + lastBeat.seconds
        let perSecond = last.height / CGFloat(max(lastBeat.seconds, 0.01))
        return min(bounds.maxY - 12, last.maxY + Self.gap + CGFloat(seconds - total) * min(perSecond, 6))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !beats.isEmpty else {
            let text = "写下第一段，这里会按朗读时长排出节奏" as NSString
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            text.draw(in: bounds.insetBy(dx: 8, dy: bounds.height / 2 - 20), withAttributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: style,
            ])
            return
        }
        if blockRects.count != beats.count { blockRects = Self.layoutBlocks(beats, target: targetSeconds, in: bounds) }
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let previewStyle = NSMutableParagraphStyle()
        previewStyle.lineBreakMode = .byTruncatingTail
        for (index, (beat, rect)) in zip(beats, blockRects).enumerated() {
            let fill: NSColor = index == currentIndex ? NSColor.controlAccentColor.withAlphaComponent(0.14)
                : index == 0 ? Self.hookFill : NSColor.labelColor.withAlphaComponent(0.05)
            fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            if index == currentIndex {
                let ring = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
                ring.lineWidth = 1
                NSColor.controlAccentColor.withAlphaComponent(0.6).setStroke()
                ring.stroke()
            }
            if beat.seconds > ScriptBeat.longSeconds {
                NSColor.systemOrange.setFill()
                NSBezierPath(roundedRect: NSRect(x: rect.minX, y: rect.minY + 2, width: 2.5, height: rect.height - 4), xRadius: 1.25, yRadius: 1.25).fill()
            }
            (StudioWorkspaceView.clock(Int(beat.start)) as NSString).draw(at: NSPoint(x: 0, y: rect.minY + 3), withAttributes: [
                .font: timeFont, .foregroundColor: NSColor.tertiaryLabelColor,
            ])
            guard rect.height >= 16 else { continue }
            let seconds = "\(max(1, Int(beat.seconds.rounded()))) 秒" as NSString
            let secondsAttributes: [NSAttributedString.Key: Any] = [
                .font: timeFont, .foregroundColor: beat.seconds > ScriptBeat.longSeconds ? NSColor.systemOrange : NSColor.tertiaryLabelColor,
            ]
            let secondsWidth = seconds.size(withAttributes: secondsAttributes).width
            seconds.draw(at: NSPoint(x: rect.maxX - secondsWidth - 7, y: rect.minY + 3), withAttributes: secondsAttributes)
            let previewRect = NSRect(x: rect.minX + 8, y: rect.minY + 2, width: max(0, rect.width - secondsWidth - 22), height: 15)
            (beat.preview as NSString).draw(with: previewRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: index == currentIndex ? NSColor.labelColor : NSColor.secondaryLabelColor,
                .paragraphStyle: previewStyle,
            ])
        }
        drawTarget(timeFont: timeFont)
    }

    private func drawTarget(timeFont: NSFont) {
        guard let target = targetSeconds, let last = blockRects.last, let lastBeat = beats.last else { return }
        let total = lastBeat.start + lastBeat.seconds
        let lineY = (y(at: target)).rounded() + 0.5
        if total < target, lineY - last.maxY > 10 {
            let rest = NSRect(x: last.minX, y: last.maxY + Self.gap, width: last.width, height: lineY - last.maxY - Self.gap - 2)
            let outline = NSBezierPath(roundedRect: rest.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            outline.setLineDash([3, 3], count: 2, phase: 0)
            outline.lineWidth = 1
            NSColor.tertiaryLabelColor.setStroke()
            outline.stroke()
            if rest.height >= 16 {
                let note = "还能说 \(Int((target - total).rounded())) 秒" as NSString
                note.draw(at: NSPoint(x: rest.minX + 8, y: rest.minY + 3), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor,
                ])
            }
        }
        let line = NSBezierPath()
        line.move(to: NSPoint(x: Self.gutter - 4, y: lineY))
        line.line(to: NSPoint(x: bounds.maxX, y: lineY))
        line.setLineDash([3, 2], count: 2, phase: 0)
        line.lineWidth = 1
        NSColor.systemOrange.withAlphaComponent(0.85).setStroke()
        line.stroke()
        let label = "目标 \(StudioWorkspaceView.clock(Int(target)))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: timeFont, .foregroundColor: NSColor.systemOrange]
        let size = label.size(withAttributes: attributes)
        let labelY = lineY + size.height + 2 > bounds.maxY ? lineY - size.height - 1 : lineY + 1
        label.draw(at: NSPoint(x: bounds.maxX - size.width, y: labelY), withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = blockRects.firstIndex(where: { $0.insetBy(dx: 0, dy: -Self.gap / 2).contains(point) }) else { return }
        currentIndex = index
        onSelect?(beats[index])
    }

    override func resetCursorRects() {
        blockRects.forEach { addCursorRect($0, cursor: .pointingHand) }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let index = Int(bitPattern: data) - 1
        guard beats.indices.contains(index) else { return "" }
        let beat = beats[index]
        let end = StudioWorkspaceView.clock(Int((beat.start + beat.seconds).rounded()))
        return "\(StudioWorkspaceView.clock(Int(beat.start)))–\(end) · \(String(beat.preview.prefix(40)))"
    }

    /// Test hook: what a click at the centre of block `index` would select.
    func selectForTest(_ index: Int) -> ScriptBeat? {
        guard blockRects.indices.contains(index) else { return nil }
        currentIndex = index
        onSelect?(beats[index])
        return beats[index]
    }
}
