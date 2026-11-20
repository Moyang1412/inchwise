import AppKit

/// How one video sits among the same account's other videos: its rank by plays, and each number against the account's
/// median — plays directly, 赞 / 评论 / 分享 / 收藏 as a share of plays, so a small video isn't punished for being small.
struct WorkComparison {
    /// Other videos of the same account that have a play count.
    let peerCount: Int
    /// 1 = most played, counting this video among its peers.
    let viewsRank: Int?
    let medianViews: Int?
    /// Per metric label (「赞」「评论」…): this video's rate per play, and the median rate of the peers.
    let rates: [String: (own: Double, median: Double?)]

    static let minimumPeers = 3

    static func make(for work: PublishedWork, among all: [PublishedWork]) -> WorkComparison {
        let peers = all.filter { $0.accountID == work.accountID && $0.id != work.id && ($0.views ?? 0) > 0 }
        let enough = peers.count >= minimumPeers
        var rank: Int?
        if let views = work.views, enough { rank = 1 + peers.filter { ($0.views ?? 0) > views }.count }
        let medianViews = enough ? median(peers.compactMap { $0.views.map(Double.init) }).map { Int($0.rounded()) } : nil
        var rates: [String: (Double, Double?)] = [:]
        let metrics: [(String, KeyPath<PublishedWork, Int?>)] = [("赞", \.likes), ("评论", \.comments), ("分享", \.shares), ("收藏", \.collects)]
        for (label, path) in metrics {
            guard let value = work[keyPath: path], let views = work.views, views > 0 else { continue }
            let peerRates = peers.compactMap { peer -> Double? in
                guard let count = peer[keyPath: path], let views = peer.views, views > 0 else { return nil }
                return Double(count) / Double(views)
            }
            rates[label] = (Double(value) / Double(views), peerRates.count >= minimumPeers ? median(peerRates) : nil)
        }
        return WorkComparison(peerCount: peers.count, viewsRank: rank, medianViews: medianViews, rates: rates)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    /// 「高 32%」「低 18%」「持平」 — within ±5% reads as level.
    static func versus(_ own: Double, _ median: Double) -> (text: String, tone: Int) {
        guard median > 0 else { return ("", 0) }
        let change = own / median - 1
        if abs(change) < 0.05 { return ("持平", 0) }
        let percent = Int((abs(change) * 100).rounded())
        let text = percent >= 100 && change > 0 ? String(format: "%.1f 倍", own / median) : "\(change > 0 ? "高" : "低") \(percent)%"
        return (text, abs(change) >= 0.2 ? (change > 0 ? 1 : -1) : 0)
    }

    static func percent(_ rate: Double) -> String {
        rate >= 0.01 ? String(format: "%.1f%%", rate * 100) : String(format: "%.2f%%", rate * 100)
    }

    /// The line under 播放: 「9 条里第 2 · 比中位数高 32%」 — among this account's videos.
    func viewsLine(_ views: Int?) -> (text: String, tone: Int, help: String)? {
        guard let views, let rank = viewsRank, let medianViews else { return nil }
        let versus = Self.versus(Double(views), Double(medianViews))
        return ("\(peerCount + 1) 条里第 \(rank) · " + (versus.text == "持平" ? "和中位数持平" : "比中位数\(versus.text)"), versus.tone,
                "同一账号另外 \(peerCount) 条作品，播放中位数 \(PanelUI.formatMetricNumber(medianViews))")
    }

    /// The line under 赞 / 评论 …: 「赞播比 7.1% · 中位 5.2%」.
    func rateLine(_ label: String) -> (text: String, tone: Int, help: String)? {
        guard let rate = rates[label] else { return nil }
        let name = label == "赞" ? "赞播比" : "\(label)率"
        var text = "\(name) \(Self.percent(rate.own))"
        var tone = 0
        var help = "\(label)数 ÷ 播放"
        if let median = rate.median {
            text += " · 中位 \(Self.percent(median))"
            tone = Self.versus(rate.own, median).tone
            help += "；同一账号其他作品的中位数是 \(Self.percent(median))"
        }
        return (text, tone, help)
    }
}

extension WorkReviewView {
    func metricTile(_ label: String, value: Int?, delta: String?, context: (text: String, tone: Int, help: String)?) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, raised: true)
        let title = PanelUI.makeCaption(label, size: 11)
        let number = NSTextField(labelWithString: value.map { PanelUI.formatMetricNumber($0, compact: true) } ?? "—")
        number.font = NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        number.toolTip = value.map { PanelUI.formatMetricNumber($0) }
        let numberRow = NSStackView(views: [number])
        numberRow.alignment = .firstBaseline
        numberRow.spacing = 6
        if let delta {
            let change = PanelUI.makeInlineCaption(delta, size: 11)
            change.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            change.textColor = .systemOrange
            change.toolTip = "比上次取数时"
            numberRow.addArrangedSubview(change)
        }
        // Every tile keeps the third line (blank if there's nothing to compare) so the row's tiles line up.
        // Wraps to a second line in a narrow window rather than cutting the median off.
        let line = SelfSizingWrapLabel(wrappingLabelWithString: context?.text ?? " ")
        line.font = NSFont.systemFont(ofSize: 11)
        line.maximumNumberOfLines = 2
        line.cell?.truncatesLastVisibleLine = true
        line.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        line.textColor = context?.tone == 1 ? .systemGreen : context?.tone == -1 ? .systemOrange : .secondaryLabelColor
        line.toolTip = context?.help
        let stack = NSStackView(views: [title, numberRow, line])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        // Top-pinned: when a neighbour wraps and the row grows, this tile's text stays at the top, not spread down it.
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        let hug = stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -9)
        hug.priority = .init(200)
        stack.setHuggingPriority(.defaultHigh, for: .vertical)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -9),
            hug,
        ])
        card.setAccessibilityElement(true)
        card.setAccessibilityLabel([label, number.stringValue, delta, context?.text].compactMap { $0 }.joined(separator: "，"))
        return card
    }

    /// The most recent earlier video of the same account whose review says what to change next time.
    func previousImprovement(before work: PublishedWork) -> (work: PublishedWork, text: String)? {
        let peers = store.allPublishedWorks().filter { $0.accountID == work.accountID && $0.id != work.id && $0.hasReview }
        let earlier = peers.filter { other in
            guard let mine = work.publishedAt else { return true }
            return (other.publishedAt ?? .distantPast) < mine
        }
        for peer in earlier {
            let text = store.workReview(workID: peer.id).improvements.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return (peer, text) }
        }
        return nil
    }

    /// 「上一条「标题」里你写了下次要：…」 above the notes, so a review starts from the last promise.
    func renderPreviousCallout(for work: PublishedWork) {
        previousCallout.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let previous = previousImprovement(before: work) else {
            previousCallout.isHidden = true
            return
        }
        previousCallout.isHidden = false
        let shortTitle = previous.work.title.count > 18 ? String(previous.work.title.prefix(18)) + "…" : previous.work.title
        let heading = PanelUI.makeInlineCaption("上一条「\(shortTitle)」里你写了下次要：", size: 11, horizontalCompression: .defaultLow)
        heading.textColor = .secondaryLabelColor
        let body = NSTextField(wrappingLabelWithString: previous.text)
        body.font = NSFont.systemFont(ofSize: 13)
        body.maximumNumberOfLines = 3
        body.lineBreakMode = .byWordWrapping
        body.cell?.truncatesLastVisibleLine = true
        body.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let open = PanelUI.makeInlineButton("看那条", target: self, action: #selector(openPreviousTapped(_:)))
        open.identifier = NSUserInterfaceItemIdentifier(previous.work.id)
        let top = NSStackView(views: [heading, NSView(), open])
        top.alignment = .firstBaseline
        let stack = NSStackView(views: [top, body])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        top.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        body.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
        let card = ThemedLayerView()
        card.cornerRadiusValue = ThemeTokens.Radius.md
        card.dynamicBackgroundProvider = { NSColor.controlAccentColor.withAlphaComponent(0.07) }
        card.dynamicBorderProvider = { NSColor.controlAccentColor.withAlphaComponent(0.22) }
        card.borderWidthValue = 1
        PanelUI.pin(stack, inside: card, insets: NSEdgeInsets(top: 9, left: 12, bottom: 10, right: 12))
        previousCallout.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: previousCallout.widthAnchor).isActive = true
    }

    @objc func openPreviousTapped(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { select(workID: id) }
    }
}

/// A wrapping label that reports its wrapped height: it takes the width Auto Layout gives it as its line width.
final class SelfSizingWrapLabel: NSTextField {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width > 0, abs(preferredMaxLayoutWidth - newSize.width) > 0.5 else { return }
        preferredMaxLayoutWidth = newSize.width
        invalidateIntrinsicContentSize()
    }
}
