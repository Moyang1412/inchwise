import AppKit

/// The answer 复盘 starts from: did this video do better or worse than this account usually does, by how much, and what
/// to look at because of it — then every video of the account as a dot on one line, this one highlighted.
struct WorkVerdict: Equatable {
    /// 1 跑赢平常 · 0 正常发挥 · -1 低于平常 · nil 没法比（没有播放数，或账号的作品还少）
    let tone: Int?
    let badge: String
    let headline: String
    let advice: String

    static func make(for work: PublishedWork, comparison: WorkComparison) -> WorkVerdict {
        let basis = comparison.basis
        // Plays kept private (抖音, 小红书): say so once, so 「赞比平常低」 doesn't read as a mistake.
        let byLikes = basis == "赞" ? "\(PanelUI.displayPlatformName(work.platform))不公开播放数，这里按赞来比。" : ""
        guard let own = work.reviewBasis.value else {
            return WorkVerdict(tone: nil, badge: "还没有数据", headline: "这条视频还没取到播放和赞",
                               advice: "到「账号」刷新一下作品数据就能和平常比。现在可以先写下看片时的感受。")
        }
        guard let median = comparison.medianCount, let usualCount = comparison.usualCount, let rank = comparison.rank else {
            return WorkVerdict(tone: nil, badge: "样本还少",
                               headline: "这个账号有\(basis)数的作品还不到 \(WorkComparison.minimumPeers + 1) 条",
                               advice: byLikes + "攒够了就能和平常比。现在直接写下看片时的感受就好。")
        }
        let versus = WorkComparison.versus(Double(own), median)
        let total = comparison.peerCount + 1
        let place = rank == 1 ? "\(total) 条里最高" : rank == total ? "\(total) 条里最低" : "\(total) 条里第 \(rank)"
        let usual = byLikes + "平常 \(PanelUI.formatMetricNumber(usualCount, compact: true))\(basis == "赞" ? " 个赞" : "")"
        let amount = String(versus.text.dropFirst(2))   // 「高 32%」 → 「32%」
        switch versus.tone {
        case 1:
            let higher = versus.text.hasSuffix("倍") ? "\(basis)是平常的 \(versus.text)" : "\(basis)比平常高 \(amount)"
            return WorkVerdict(tone: 1, badge: "跑赢平常", headline: "\(higher)，\(place)",
                               advice: "\(usual)。先记下这条做对了什么——选题、标题还是开头——下次照着用。")
        case -1:
            let why = basis == "赞"
                ? "赞少多半是没打动人或没留到最后：看看开头有没有钩子、结尾有没有一句让人想回应的话。"
                : "播放低多半是没被点开或没留住：先看标题、封面和前 3 秒。"
            return WorkVerdict(tone: -1, badge: "低于平常", headline: "\(basis)比平常低 \(amount)，\(place)", advice: "\(usual)。\(why)")
        default:
            let detail = versus.text == "持平" ? "和平常持平" : "比平常\(versus.text)"
            // Within ±20% is still 「about usual」, but say which side: 「正常发挥」 beside 「6 条里最低」 read as a contradiction.
            let badge = versus.text == "持平" ? "正常发挥" : versus.text.hasPrefix("低") ? "略低于平常" : "略高于平常"
            return WorkVerdict(tone: 0, badge: badge, headline: "\(basis)\(detail)，\(place)",
                               advice: "\(usual)。数据平稳，挑一个最想改的地方写下来就够了。")
        }
    }

    var color: NSColor {
        switch tone {
        case 1: return .systemGreen
        case -1: return .systemOrange
        case 0: return .controlAccentColor
        default: return .secondaryLabelColor
        }
    }
}

extension WorkReviewView {
    func makeVerdictCard(for work: PublishedWork, comparison: WorkComparison) -> NSView {
        let verdict = WorkVerdict.make(for: work, comparison: comparison)
        verdictForTest = verdict
        let card = ThemedLayerView()
        card.identifier = NSUserInterfaceItemIdentifier("work-review.verdict")
        card.cornerRadiusValue = ThemeTokens.Radius.lg
        let tint = verdict.color
        // Green or orange when the video stands out; a plain card (tinted badge only) when it's about usual.
        let stands = verdict.tone == 1 || verdict.tone == -1
        card.dynamicBackgroundProvider = { stands ? tint.withAlphaComponent(0.08) : ThemeTokens.cardSurface }
        card.dynamicBorderProvider = { stands ? tint.withAlphaComponent(0.25) : ThemeTokens.hairlineBorder }
        card.borderWidthValue = 1

        let badge = PillBadgeView(text: verdict.badge, tint: tint, textColor: tint, attention: true)
        let headline = NSTextField(labelWithString: verdict.headline)
        headline.font = NSFont.systemFont(ofSize: 15, weight: .medium)   // the badge beside it carries the emphasis
        headline.lineBreakMode = .byTruncatingTail
        headline.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        headline.toolTip = verdict.headline
        let top = NSStackView(views: [badge, headline])
        top.alignment = .centerY
        top.spacing = 10
        let advice = SelfSizingWrapLabel(wrappingLabelWithString: verdict.advice)
        advice.font = NSFont.systemFont(ofSize: 12.5)
        advice.textColor = .secondaryLabelColor
        advice.maximumNumberOfLines = 2
        advice.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        var rows: [NSView] = [top, advice]

        // The same videos the rank counts (the account's videos with plays), plus this one even at 0 plays — so
        // 「4 条里最低」 has four dots and its own among them.
        let peers = store.allPublishedWorks().filter { other in
            let theirs = other.reviewBasis
            return other.accountID == work.accountID && theirs.label == comparison.basis
                && ((theirs.value ?? 0) > 0 || (other.id == work.id && theirs.value != nil))
        }
        if verdict.tone != nil, let median = comparison.medianCount, peers.count > 1 {
            let strip = PeerStripView(points: peers.map { .init(id: $0.id, title: $0.title, views: $0.reviewBasis.value ?? 0) },
                                      currentID: work.id, median: median, tint: tint, basis: comparison.basis)
            strip.onSelect = { [weak self] id in self?.select(workID: id) }
            peerStripForTest = strip
            rows.append(strip)
            rows.append(strip.caption)
        } else {
            peerStripForTest = nil
        }
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(10, after: advice)
        stack.setCustomSpacing(2, after: rows.count > 2 ? rows[2] : advice)
        for row in rows where !(row is NSStackView) { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        top.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
        PanelUI.pin(stack, inside: card, insets: NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16))
        card.setAccessibilityElement(true)
        card.setAccessibilityLabel("\(verdict.badge)：\(verdict.headline)。\(verdict.advice)")
        return card
    }
}

/// Every video of the account as a dot on one line, by plays (log scale, so a hit doesn't squash the rest), with a
/// tick at the usual (median). This video is the big dot. Hover a dot to see which video it is; click to open it.
final class PeerStripView: NSView {
    struct Point: Equatable { let id: String; let title: String; let views: Int }

    var onSelect: ((String) -> Void)?
    let caption = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .defaultLow)
    private let points: [Point]
    private let currentID: String
    private let median: Double
    private let tint: NSColor
    /// What the dots are placed by: 「播放」, or 「赞」 where plays are private.
    private let basis: String
    /// The log of the fewest and most plays — the ends of the line, worked out once rather than per dot.
    private let logRange: (low: Double, high: Double)
    private var hoveredID: String? { didSet { if hoveredID != oldValue { needsDisplay = true; updateCaption() } } }
    private var restingCaption: String { "每个点是这个账号的一条视频，越靠右\(basis)越多 · 点一下打开那条" }

    init(points: [Point], currentID: String, median: Double, tint: NSColor, basis: String = "播放") {
        self.basis = basis
        self.points = points
        self.currentID = currentID
        self.median = median
        self.tint = tint
        let logs = points.map { log10(Double(max($0.views, 1))) }
        logRange = (logs.min() ?? 0, logs.max() ?? 1)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        caption.textColor = .tertiaryLabelColor
        caption.lineBreakMode = .byTruncatingTail
        updateCaption()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("这个账号 \(points.count) 条视频的\(basis)分布")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var inset: CGFloat { 10 }
    private var trackY: CGFloat { 12 }

    /// Where `views` sits on the line: log scale between the smallest and largest of the account's videos.
    func x(for views: Int) -> CGFloat { x(for: Double(views)) }

    func x(for views: Double) -> CGFloat {
        let span = max(logRange.high - logRange.low, 0.0001)
        let t = min(max((log10(max(views, 1)) - logRange.low) / span, 0), 1)
        return inset + CGFloat(t) * max(bounds.width - inset * 2, 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(roundedRect: NSRect(x: inset, y: trackY - 1, width: max(bounds.width - inset * 2, 0), height: 2),
                                 xRadius: 1, yRadius: 1)
        NSColor.labelColor.withAlphaComponent(0.10).setFill()
        track.fill()

        // The usual: a short tick with 「平常」 above it.
        let mx = x(for: median)
        let tick = NSBezierPath(rect: NSRect(x: mx - 0.75, y: trackY - 6, width: 1.5, height: 12))
        NSColor.secondaryLabelColor.withAlphaComponent(0.7).setFill()
        tick.fill()
        let label = NSAttributedString(string: "平常", attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
                                                                   .foregroundColor: NSColor.tertiaryLabelColor])
        let size = label.size()
        label.draw(at: NSPoint(x: min(max(mx - size.width / 2, 0), bounds.width - size.width), y: trackY + 8))

        for point in points where point.id != currentID {
            let px = x(for: point.views)
            let hovered = point.id == hoveredID
            let r: CGFloat = hovered ? 4.5 : 3.2
            (hovered ? NSColor.labelColor.withAlphaComponent(0.65) : NSColor.labelColor.withAlphaComponent(0.28)).setFill()
            NSBezierPath(ovalIn: NSRect(x: px - r, y: trackY - r, width: r * 2, height: r * 2)).fill()
        }
        if let own = points.first(where: { $0.id == currentID }) {
            let px = x(for: own.views)
            NSColor.textBackgroundColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: px - 7.5, y: trackY - 7.5, width: 15, height: 15)).fill()
            tint.setFill()
            NSBezierPath(ovalIn: NSRect(x: px - 5.5, y: trackY - 5.5, width: 11, height: 11)).fill()
        }
    }

    /// How far from a dot still counts as on it — the same box for hover, click and the hand cursor.
    private static let hitHalfWidth: CGFloat = 8, hitHalfHeight: CGFloat = 14

    /// The dot under `location`. Ties (two videos with the same plays) go to this video for hover, since it's drawn
    /// on top; a click skips it (it's already open) so the one underneath can still be opened.
    private func point(near location: NSPoint, forClick: Bool = false) -> Point? {
        guard abs(location.y - trackY) <= Self.hitHalfHeight else { return nil }
        let candidates = points.filter { abs(x(for: $0.views) - location.x) <= Self.hitHalfWidth && !(forClick && $0.id == currentID) }
        return candidates.min { a, b in
            let da = abs(x(for: a.views) - location.x), db = abs(x(for: b.views) - location.x)
            return da != db ? da < db : (a.id == currentID && b.id != currentID)
        }
    }

    private func updateCaption() {
        guard let id = hoveredID, let point = points.first(where: { $0.id == id }) else {
            caption.stringValue = restingCaption
            caption.textColor = .tertiaryLabelColor
            return
        }
        let mine = id == currentID ? "（这一条）" : ""
        caption.stringValue = "「\(point.title)」\(mine) · \(basis) \(PanelUI.formatMetricNumber(point.views, compact: true))"
        caption.textColor = .secondaryLabelColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hoveredID = point(near: convert(event.locationInWindow, from: nil))?.id }
    override func mouseExited(with event: NSEvent) { hoveredID = nil }
    override func mouseDown(with event: NSEvent) {
        guard let hit = point(near: convert(event.locationInWindow, from: nil), forClick: true) else { return }
        onSelect?(hit.id)
    }
    override func resetCursorRects() {
        for point in points where point.id != currentID {
            addCursorRect(NSRect(x: x(for: point.views) - Self.hitHalfWidth, y: trackY - Self.hitHalfHeight,
                                 width: Self.hitHalfWidth * 2, height: Self.hitHalfHeight * 2), cursor: .pointingHand)
        }
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    var dotCountForTest: Int { points.count }
    func hoverForTest(_ id: String?) { hoveredID = id }
}
