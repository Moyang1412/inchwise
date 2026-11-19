import AVFoundation
import AppKit

/// 审片 with no 成片 yet: one 16:9 dashed stage you drop the cut onto, and a plain list of what review will check.
final class ReviewDropStage: NSView {
    var onDropFileURL: ((URL) -> Void)?
    private(set) var isDropHighlighted = false { didSet { needsDisplay = true } }
    let scriptLine = PanelUI.makeInlineCaption("", size: 12)
    private(set) var linkButton: NSButton!
    private let accepted: Set<String> = ["mp4", "mov", "m4v"]

    init(target: AnyObject, linkVideo: Selector, linkOther: Selector) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("review.drop-stage")
        registerForDraggedTypes([.fileURL])

        let glyph = NSImageView(image: BrandGlyphs.tile(for: .review, size: 44))
        glyph.setAccessibilityElement(false)
        let title = NSTextField(labelWithString: "把成片拖到这里")
        title.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        let subtitle = PanelUI.makeInlineCaption("MP4 或 MOV。放进来就能边看边在某一秒记下问题", size: 12)
        subtitle.textColor = .secondaryLabelColor
        let link = PanelUI.makeActionButton("关联成片…", target: target, action: linkVideo, prominent: true)
        linkButton = link
        let other = PanelUI.makeInlineButton("先关联其他素材…", target: target, action: linkOther)
        other.font = NSFont.systemFont(ofSize: 12)
        let buttons = NSStackView(views: [link, other])
        buttons.spacing = ThemeTokens.Spacing.md
        buttons.alignment = .centerY
        let stack = NSStackView(views: [glyph, title, subtitle, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(12, after: glyph)
        stack.setCustomSpacing(16, after: subtitle)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
        ])
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        setAccessibilityLabel("成片投放区")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: ThemeTokens.Radius.lg, yRadius: ThemeTokens.Radius.lg)
        (isDropHighlighted ? NSColor.controlAccentColor.withAlphaComponent(0.07) : NSColor.labelColor.withAlphaComponent(0.025)).setFill()
        path.fill()
        path.lineWidth = isDropHighlighted ? 2 : 1.25
        if !isDropHighlighted { path.setLineDash([6, 5], count: 2, phase: 0) }
        (isDropHighlighted ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).setStroke()
        path.stroke()
    }

    private func matchingURL(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first { accepted.contains($0.pathExtension.lowercased()) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard matchingURL(sender) != nil else { return [] }
        isDropHighlighted = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { isDropHighlighted = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropHighlighted = false
        guard let url = matchingURL(sender) else { return false }
        onDropFileURL?(url)
        return true
    }

    /// The four checks 审片 runs, as quiet chips under the stage.
    static func makeChecksRow() -> NSView {
        let items = [("bolt", "前 5 秒钩子"), ("text.bubble", "开场套话"), ("rectangle.dashed", "封面安全区"), ("checklist", "批注都改完")]
        let chips = items.map { symbol, text -> NSView in
            let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
            icon.symbolConfiguration = .init(pointSize: 11, weight: .regular)
            icon.contentTintColor = .secondaryLabelColor
            let label = PanelUI.makeInlineCaption(text, size: 12)
            label.textColor = .secondaryLabelColor
            let chip = NSStackView(views: [icon, label])
            chip.spacing = 5
            chip.alignment = .centerY
            return chip
        }
        let title = PanelUI.makeInlineCaption("审片时会帮你看", size: 12)
        title.textColor = .tertiaryLabelColor
        let row = NSStackView(views: [title] + chips)
        row.spacing = ThemeTokens.Spacing.lg
        row.alignment = .centerY
        row.setCustomSpacing(ThemeTokens.Spacing.md, after: title)
        row.identifier = NSUserInterfaceItemIdentifier("review.drop-stage.checks")
        return row
    }
}

/// Under the player: the cut's duration as a track, the script's paragraph boundaries from 创作台 (to see whether
/// the edit kept the written rhythm), each note as a dot (orange open, green fixed), and the playhead. Click to seek.
final class ReviewTimelineStrip: NSView, NSViewToolTipOwner {
    struct Marker: Equatable { let seconds: Double; let resolved: Bool; let text: String }
    var duration: Double = 0 { didSet { if duration != oldValue { needsDisplay = true } } }
    var beats: [ScriptBeat] = [] { didSet { if beats != oldValue { needsDisplay = true } } }
    var markers: [Marker] = [] { didSet { if markers != oldValue { needsDisplay = true } } }
    var playhead: Double = 0 { didSet { if abs(playhead - oldValue) > 0.05 { needsDisplay = true } } }
    var onSeek: ((Double) -> Void)?

    static let height: CGFloat = 34
    private let inset: CGFloat = 8

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier("review.timeline")
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("成片时间轴")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The script's length often differs from the cut; both are drawn on the cut's scale, so a script beat past
    /// the end shows the edit is shorter than written.
    func x(for seconds: Double) -> CGFloat {
        guard duration > 0 else { return inset }
        let usable = bounds.width - inset * 2
        return inset + usable * CGFloat(min(max(seconds / duration, 0), 1))
    }

    func seconds(at x: CGFloat) -> Double {
        let usable = max(1, bounds.width - inset * 2)
        return max(0, min(duration, Double((x - inset) / usable) * duration))
    }

    override func draw(_ dirtyRect: NSRect) {
        let trackY: CGFloat = 20
        let track = NSRect(x: inset, y: trackY - 2, width: bounds.width - inset * 2, height: 4)
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        guard duration > 0 else { return }

        // Played part.
        NSColor.controlAccentColor.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: x(for: playhead) - track.minX, height: track.height),
                     xRadius: 2, yRadius: 2).fill()

        // First 5 seconds: the hook window, as its own line under the track so it never muddies the played part.
        NSColor.systemOrange.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.maxY + 4, width: x(for: 5) - track.minX, height: 2),
                     xRadius: 1, yRadius: 1).fill()

        // Script beat boundaries with their start time above.
        let small: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        var lastLabelMaxX: CGFloat = -.greatestFiniteMagnitude
        for beat in beats.dropFirst() {
            let bx = x(for: beat.start).rounded() + 0.5
            NSColor.secondaryLabelColor.withAlphaComponent(beat.start > duration ? 0.25 : 0.6).setFill()
            NSRect(x: bx - 0.5, y: trackY - 6, width: 1, height: 12).fill()
            let label = StudioWorkspaceView.clock(Int(beat.start)) as NSString
            let width = label.size(withAttributes: small).width
            if bx - width / 2 > lastLabelMaxX + 4, beat.start <= duration {
                label.draw(at: NSPoint(x: bx - width / 2, y: 0), withAttributes: small)
                lastLabelMaxX = bx + width / 2
            }
        }

        for marker in markers {
            let mx = x(for: marker.seconds)
            let dot = NSRect(x: mx - 4, y: trackY - 4, width: 8, height: 8)
            (marker.resolved ? NSColor.systemGreen : NSColor.systemOrange).setFill()
            NSBezierPath(ovalIn: dot).fill()
            NSColor.textBackgroundColor.setStroke()
            let ring = NSBezierPath(ovalIn: dot)
            ring.lineWidth = 1.5
            ring.stroke()
        }

        let px = x(for: playhead).rounded()
        NSColor.labelColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: px - 1, y: trackY - 8, width: 2, height: 16), xRadius: 1, yRadius: 1).fill()
    }

    override func mouseDown(with event: NSEvent) { seek(event) }
    override func mouseDragged(with event: NSEvent) { seek(event) }

    private func seek(_ event: NSEvent) {
        guard duration > 0 else { return }
        let target = seconds(at: convert(event.locationInWindow, from: nil).x)
        playhead = target
        onSeek?(target)
    }

    override func accessibilityValue() -> Any? { StudioWorkspaceView.clock(Int(playhead)) }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let seconds = seconds(at: point.x)
        if let near = markers.first(where: { abs(x(for: $0.seconds) - point.x) <= 6 }) {
            return "\(StudioWorkspaceView.clock(Int(near.seconds))) · \(near.text)"
        }
        let beat = beats.last { $0.start <= seconds }
        return StudioWorkspaceView.clock(Int(seconds)) + (beat.map { " · 脚本：\(String($0.preview.prefix(24)))" } ?? "")
    }

    override func layout() {
        super.layout()
        removeAllToolTips()
        addToolTip(bounds, owner: self, userData: nil)
    }
}

extension MediaReviewWorkspaceView {
    /// The no-cut state: a centred 16:9 stage (≤ 640 pt), the checks row and, when 创作台 has a script, its length.
    func makeEmptyPreview() -> NSView {
        let dropCard = PanelUI.makeCard(filled: false)
        dropCard.acceptedDropExtensions = ["mp4", "mov"]
        dropCard.onDropFileURL = { [weak self] url in self?.importReviewAsset(url, targetID: self?.store.selectedID) }
        dropStage.onDropFileURL = dropCard.onDropFileURL
        dropStage.scriptLine.textColor = .tertiaryLabelColor
        let checks = ReviewDropStage.makeChecksRow()
        let column = NSStackView(views: [dropStage, checks, dropStage.scriptLine])
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = ThemeTokens.Spacing.md
        column.setCustomSpacing(ThemeTokens.Spacing.lg, after: dropStage)
        column.detachesHiddenViews = true
        column.translatesAutoresizingMaskIntoConstraints = false
        dropCard.addSubview(column)
        let wide = dropStage.widthAnchor.constraint(equalTo: dropCard.widthAnchor, constant: -48)
        wide.priority = .defaultHigh
        let tall = dropStage.heightAnchor.constraint(lessThanOrEqualTo: dropCard.heightAnchor, constant: -120)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: dropCard.centerXAnchor),
            column.centerYAnchor.constraint(equalTo: dropCard.centerYAnchor, constant: -12),
            dropStage.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            dropStage.widthAnchor.constraint(equalTo: dropStage.heightAnchor, multiplier: 16.0 / 9.0),
            dropStage.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
            wide, tall,
        ])
        return dropCard
    }

    func removeTimeObserver() {
        if let token = timeObserver { timeObserverPlayer?.removeTimeObserver(token) }
        timeObserver = nil
        timeObserverPlayer = nil
    }

    /// Keep the strip's data in step with the item and the player.
    func refreshTimelineStrip() {
        dropStage.superview?.isHidden = store.selectedItem == nil
        guard let item = store.selectedItem else {
            timelineStrip.isHidden = true
            timelineStripHeight.constant = 0
            return
        }
        timelineStrip.beats = ScriptBeat.beats(in: item.body, wordsPerMinute: item.wordsPerMinute)
        timelineStrip.markers = item.reviewNotes.map { .init(seconds: $0.timecodeSeconds, resolved: $0.resolved, text: $0.note) }
        dropStage.scriptLine.stringValue = Self.scriptLine(for: timelineStrip.beats)
        dropStage.scriptLine.isHidden = timelineStrip.beats.isEmpty
        guard let player = playerView.player, !playerStageView.isHidden else {
            timelineStrip.isHidden = true
            timelineStripHeight.constant = 0
            return
        }
        timelineStrip.isHidden = false
        timelineStripHeight.constant = ReviewTimelineStrip.height
        if timeObserverPlayer !== player {
            if let token = timeObserver, let old = timeObserverPlayer { old.removeTimeObserver(token) }
            timeObserverPlayer = player
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self, let item = self.playerView.player?.currentItem else { return }
                    let duration = item.duration.seconds
                    if duration.isFinite, duration > 0 { self.timelineStrip.duration = duration }
                    self.timelineStrip.playhead = time.seconds.isFinite ? time.seconds : 0
                }
            }
        }
    }

    static func scriptLine(for beats: [ScriptBeat]) -> String {
        guard !beats.isEmpty else { return "" }
        let total = Int(ceil(beats.reduce(0) { $0 + $1.seconds }))
        return "脚本约 \(StudioWorkspaceView.clock(total))，分 \(beats.count) 段 · 成片进来后会在时间轴上对照节奏"
    }

    func seekTimeline(to seconds: Double) {
        playerView.player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        tcField.stringValue = String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}
