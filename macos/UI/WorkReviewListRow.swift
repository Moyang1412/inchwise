import AppKit

/// A video's plays against its account's usual (the median), for the 复盘 list: 「↑32%」 green, 「↓28%」 orange; nothing
/// when it's level or the account has too few videos to say.
struct ReviewPace: Equatable {
    let text: String
    let tone: Int

    static func make(value: Int?, median: Double?) -> ReviewPace? {
        guard let value, let median, median > 0 else { return nil }
        let versus = WorkComparison.versus(Double(value), median)
        guard !versus.text.isEmpty, versus.text != "持平" else { return nil }
        if versus.text.hasSuffix("倍") { return ReviewPace(text: "↑" + versus.text.replacingOccurrences(of: " ", with: ""), tone: versus.tone) }
        let low = versus.text.hasPrefix("低")
        let number = versus.text.dropFirst(2)   // 「高 32%」 → 「32%」
        return ReviewPace(text: (low ? "↓" : "↑") + number, tone: versus.tone)
    }

    /// Per video (by id): the median plays (or 赞, see `reviewBasis`) of the account's *other* videos — the same 平常
    /// the detail's verdict uses — when there are at least `WorkComparison.minimumPeers` of them.
    static func medians(_ works: [PublishedWork]) -> [String: Double] {
        func key(_ work: PublishedWork) -> String { work.accountID + "\u{1}" + work.reviewBasis.label }
        var counts: [String: [Double]] = [:]
        for work in works { if let value = work.reviewBasis.value, value > 0 { counts[key(work), default: []].append(Double(value)) } }
        let sorted = counts.mapValues { $0.sorted() }
        var result: [String: Double] = [:]
        for work in works {
            guard let value = work.reviewBasis.value, var others = sorted[key(work)] else { continue }
            if value > 0, let own = others.firstIndex(of: Double(value)) { others.remove(at: own) }
            guard others.count >= WorkComparison.minimumPeers else { continue }
            let mid = others.count / 2
            result[work.id] = others.count % 2 == 0 ? (others[mid - 1] + others[mid]) / 2 : others[mid]
        }
        return result
    }
}

/// Reviewed: a filled check. Not yet: an empty ring — the list reads as what's left to do. Marked done just now, the
/// disc pops in and the check draws itself.
final class ReviewStatusMark: NSView {
    var reviewed: Bool { didSet { needsDisplay = true } }
    /// The check stroke while it draws in (the disc under it is drawn as usual).
    private var drawingCheck: CAShapeLayer?
    var isDrawingCheckForTest: Bool { drawingCheck != nil }

    func celebrate() {
        guard reviewed, !Motion.reduced, let window else { return }
        if bounds.isEmpty { window.contentView?.layoutSubtreeIfNeeded() }   // a row the save has only just made
        guard !bounds.isEmpty else { return }
        wantsLayer = true
        drawingCheck?.removeFromSuperlayer()
        let stroke = CAShapeLayer()
        stroke.frame = bounds
        let points = Self.checkPoints(in: bounds), path = CGMutablePath()
        path.addLines(between: points)
        stroke.path = path
        stroke.fillColor = nil
        var checkColor = NSColor.white.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            checkColor = SketchStyle.primaryText.cgColor
        }
        stroke.strokeColor = checkColor
        stroke.lineWidth = 1.7
        stroke.lineCap = .round
        stroke.lineJoin = .round
        layer?.addSublayer(stroke)
        drawingCheck = stroke
        needsDisplay = true
        Motion.pop(self, from: 0.55)
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.28
        draw.beginTime = stroke.convertTime(CACurrentMediaTime(), from: nil) + 0.12
        draw.fillMode = .backwards
        draw.timingFunction = Motion.easeOut
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak stroke] in
            MainActor.assumeIsolated {
                guard let self, let stroke, self.drawingCheck === stroke else { return }
                stroke.removeFromSuperlayer()
                self.drawingCheck = nil
                self.needsDisplay = true
            }
        }
        stroke.add(draw, forKey: "review.check")
        CATransaction.commit()
    }

    private static func checkPoints(in bounds: NSRect) -> [NSPoint] {
        [NSPoint(x: bounds.minX + 4.6, y: bounds.midY + 0.2), NSPoint(x: bounds.minX + 7.1, y: bounds.midY - 2.4),
         NSPoint(x: bounds.maxX - 4.2, y: bounds.midY + 2.8)]
    }

    init(reviewed: Bool) {
        self.reviewed = reviewed
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 16).isActive = true
        heightAnchor.constraint(equalToConstant: 16).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let stroke = drawingCheck {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                stroke.strokeColor = SketchStyle.primaryText.cgColor
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5))
        guard reviewed else {
            ring.lineWidth = 1.3
            SketchStyle.inkBorder.setStroke()
            ring.stroke()
            return
        }
        SketchStyle.primaryFill.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        guard drawingCheck == nil else { return }
        let check = NSBezierPath(), points = Self.checkPoints(in: bounds)
        check.move(to: points[0])
        points.dropFirst().forEach { check.line(to: $0) }
        check.lineWidth = 1.7
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        SketchStyle.primaryText.setStroke()
        check.stroke()
    }
}

/// One row of the 复盘 list: status · title (two lines, broken near the middle) / time · platform · account ·
/// plays with how they compare to usual. The list column has a fixed width, so the title's width is known up front
/// and the text is set once — nothing here changes during layout.
final class ReviewListRow: ThemedLayerView {
    let work: PublishedWork
    var onActivate: (() -> Void)?
    var isSelectedRow = false { didSet { if isSelectedRow != oldValue { updateFill(animated: true) } } }
    private var hovering = false { didSet { if hovering != oldValue { updateFill(animated: true) } } }
    private let mark: ReviewStatusMark
    private(set) var titleText = ""
    let pace: ReviewPace?
    /// The peer median the row was made with (复盘 keeps a row while its work and this are unchanged).
    let median: Double?

    static let trailingWidth: CGFloat = 58
    static let insets = NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 8)
    static let spacing: CGFloat = 9
    static let titleFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)

    /// The title's width in a row `rowWidth` wide.
    static func titleWidth(rowWidth: CGFloat) -> CGFloat {
        // Less a margin for the scroller and the list's own insets, so the label is never wider than its row allows.
        rowWidth - insets.left - insets.right - 16 - trailingWidth - spacing * 3 - 12
    }

    init(work: PublishedWork, median: Double?, rowWidth: CGFloat) {
        self.work = work
        mark = ReviewStatusMark(reviewed: work.hasReview)
        pace = ReviewPace.make(value: work.reviewBasis.value, median: median)
        self.median = median
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("review-row.\(work.id)")
        cornerRadiusValue = ThemeTokens.Radius.md
        updateFill()

        let width = Self.titleWidth(rowWidth: rowWidth)
        // The cell draws text 2 pt in from each side, so the break is chosen for the width the text really gets.
        titleText = TitleWrap.balanced(work.title, font: Self.titleFont, width: width - 5)
        let title = NSTextField(wrappingLabelWithString: titleText)
        title.font = Self.titleFont
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byWordWrapping
        title.cell?.truncatesLastVisibleLine = true
        title.preferredMaxLayoutWidth = width
        // Exactly the width the break was chosen for: a wider label put the break in the wrong place, a narrower one
        // cut a title that should have taken two lines. The slack (if any) goes to the gap before the numbers.
        title.widthAnchor.constraint(equalToConstant: width).isActive = true
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.toolTip = work.title

        let meta = NSTextField(labelWithAttributedString: Self.metaLine(work))
        meta.maximumNumberOfLines = 1
        meta.usesSingleLineMode = true
        meta.cell?.wraps = false
        meta.lineBreakMode = .byTruncatingTail
        meta.cell?.truncatesLastVisibleLine = true
        meta.setContentCompressionResistancePriority(.init(240), for: .horizontal)

        let text = NSStackView(views: [title, meta])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        meta.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor).isActive = true
        meta.widthAnchor.constraint(lessThanOrEqualToConstant: width + Self.trailingWidth).isActive = true
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)

        // Plays; 「46 赞」 where the platform keeps plays private, so the column never shows a row of zeros.
        let basis = work.reviewBasis
        let number = PublishedWorkFormat.number(basis.value)
        let views = NSTextField(labelWithString: basis.label == "赞" ? number + " 赞" : number)
        views.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        views.textColor = .labelColor
        views.alignment = .right
        views.lineBreakMode = .byClipping
        views.toolTip = basis.value.map { value in
            basis.label == "赞" ? "赞 \(PanelUI.formatMetricNumber(value))（\(PanelUI.displayPlatformName(work.platform))不公开播放数）"
                : "播放 \(PanelUI.formatMetricNumber(value))"
        }
        let trailing = NSStackView(views: [views])
        trailing.orientation = .vertical
        trailing.alignment = .trailing
        trailing.spacing = 1
        if let pace {
            let label = NSTextField(labelWithString: pace.text)
            label.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
            label.textColor = pace.tone > 0 ? .systemGreen : pace.tone < 0 ? .systemOrange : .secondaryLabelColor
            label.alignment = .right
            label.toolTip = "和这个账号平常的\(basis.label)比（中位数）"
            trailing.addArrangedSubview(label)
        }
        trailing.widthAnchor.constraint(equalToConstant: Self.trailingWidth).isActive = true
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [mark, text, gap, trailing])
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = Self.spacing
        PanelUI.pin(row, inside: self, insets: Self.insets)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        updateAccessibilityLabel()
        setAccessibilityHelp("打开复盘")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isReviewedMarkForTest: Bool { mark.reviewed }
    var isCelebratingForTest: Bool { mark.isDrawingCheckForTest }

    /// A kept row shows its work's stored state again (a check set as notes saved may since have been undone by a
    /// restored backup).
    func reconcileReviewed() { if mark.reviewed != work.hasReview { setReviewed(work.hasReview) } }

    /// `celebrate`: the user just finished this review (the check draws itself); a reload only shows the state.
    func setReviewed(_ reviewed: Bool, celebrate: Bool = false) {
        mark.reviewed = reviewed
        if reviewed, celebrate { mark.celebrate() }
        updateAccessibilityLabel()
    }

    /// A few pieces of confetti off the check (once per review: a row rebuilt mid-draw redraws only the check).
    func throwConfetti() { Motion.confetti(from: mark, pieces: 12, spread: 0.45) }

    private func updateAccessibilityLabel() {
        let basis = work.reviewBasis
        setAccessibilityLabel([work.title, mark.reviewed ? "已复盘" : "还没复盘", "\(basis.label) \(PublishedWorkFormat.number(basis.value))",
                               pace.map { "比平常\($0.text)" }].compactMap { $0 }.joined(separator: "，"))
    }

    /// 「23:26 · ● B站 · 墨点实验室」 — the platform's dot in its colour.
    static func metaLine(_ work: PublishedWork) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 11)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let line = NSMutableAttributedString()
        func add(_ text: String, _ color: NSColor = .secondaryLabelColor) {
            line.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]))
        }
        if let time = PublishedWorkFormat.time(work) { add(time + "  ") }
        line.append(PlatformLogo.attachment(for: work.platform, font: font))
        add(" " + PanelUI.displayPlatformName(work.platform) + " · " + work.brand)
        return line
    }

    private func updateFill(animated: Bool = false) {
        let selected = isSelectedRow, hover = hovering
        dynamicBackgroundProvider = {
            selected ? SketchStyle.cardPaper : hover ? SketchStyle.inkWash : .clear
        }
        dynamicBorderProvider = { selected ? SketchStyle.inkStrongBorder : nil }
        borderWidthValue = selected ? 1.0 : 0
        if animated, window != nil {
            animateAppearanceChange(duration: Motion.quick)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) {
        Motion.press(self, down: false)
        hovering = false
    }
    override func mouseDown(with event: NSEvent) {
        Motion.press(self, down: true, amount: 0.992)
        onActivate?()
    }
    override func mouseUp(with event: NSEvent) {
        Motion.press(self, down: false)
        super.mouseUp(with: event)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func accessibilityPerformPress() -> Bool { onActivate?(); return onActivate != nil }
}

/// 「已复盘 3 / 30」's bar: a rounded track filled to the share done, gliding smoothly on a spring when progress changes.
final class ReviewProgressBar: NSView {
    private let track = ThemedLayerView()
    private let fill = ThemedLayerView()
    private var lastLayoutSize: CGSize = .zero
    var fraction: CGFloat = 0 {
        didSet {
            let clamped = min(max(fraction, 0), 1)
            if clamped != fraction { fraction = clamped; return }
            guard abs(fraction - oldValue) > 0.0005 else { return }
            updateFill(animated: true)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        track.dynamicBackgroundProvider = { SketchStyle.cardPaper }
        track.dynamicBorderProvider = { SketchStyle.inkBorder }
        track.borderWidthValue = 0.9
        fill.dynamicBackgroundProvider = { SketchStyle.primaryFill }
        addSubview(track)
        addSubview(fill)
        fill.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 6) }

    override func layout() {
        super.layout()
        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        let radius = bounds.height / 2
        track.frame = bounds
        track.cornerRadiusValue = radius
        fill.cornerRadiusValue = radius
        updateFill(animated: false)
    }

    private func updateFill(animated: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let targetWidth = fraction > 0 ? max(bounds.height, bounds.width * fraction) : 0
        let currentScale = (fill.layer?.presentation()?.value(forKeyPath: "transform.scale.x") as? CGFloat) ?? 1
        let visualWidth = fill.isHidden ? 0 : fill.frame.width * currentScale
        guard targetWidth > 0 else {
            fill.layer?.removeAnimation(forKey: "review.progress")
            fill.frame = NSRect(x: 0, y: 0, width: 0, height: bounds.height)
            fill.isHidden = true
            return
        }
        fill.isHidden = false
        fill.frame = NSRect(x: 0, y: 0, width: targetWidth, height: bounds.height)
        guard animated, !Motion.reduced, window != nil, abs(visualWidth - targetWidth) > 0.5, let layer = fill.layer else {
            fill.layer?.removeAnimation(forKey: "review.progress")
            return
        }
        let spring = Motion.smoothSpring(keyPath: "transform.scale.x")
        spring.fromValue = max(visualWidth / targetWidth, 0.001)
        spring.toValue = 1
        layer.add(spring, forKey: "review.progress")
    }
}
