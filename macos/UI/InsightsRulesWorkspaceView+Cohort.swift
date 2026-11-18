import AppKit
import Foundation

extension InsightsRulesWorkspaceView {
    func loadCohortReview(for itemID: String) {
        cancelCohortReview()
        guard let input = store.cohortReviewInput(for: itemID) else { return }
        let snapshot = store.snapshot
        let generation = store.itemsGeneration
        let host = NSStackView()
        host.orientation = .vertical
        PanelUI.addFullWidthRow(PanelUI.makeCaption("正在计算…"), to: host)
        PanelUI.addFullWidthRow(host, to: metricsStack)
        cohortTask = Task { [weak self, weak host] in
            guard !Task.isCancelled else { return }
            let review = await Task.detached(priority: .userInitiated) { CohortReviewEngine.compute(input) }.value
            guard !Task.isCancelled, let self, let host,
                  metricsStack.arrangedSubviews.contains(where: { $0 === host }), store.selectedID == itemID,
                  store.itemsGeneration == generation,
                  store.snapshot.stateID == snapshot.stateID, store.snapshot.revision == snapshot.revision,
                  store.snapshot.hash == snapshot.hash else { return }
            host.arrangedSubviews.forEach { $0.removeFromSuperview() }
            PanelUI.addFullWidthRow(buildCohortReviewCard(review), to: host)
        }
    }

    func cancelCohortReview() {
        cohortTask?.cancel()
        cohortTask = nil
    }

    private func buildCohortReviewCard(_ review: EpisodeCohortReview) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        card.setContentCompressionResistancePriority(.init(490), for: .horizontal)

        let title = PanelUI.makeSectionTitle("历史对照 · D+1 / D+3 / D+7", size: 13.5)
        let badgeText = review.brand.isEmpty ? "默认品牌" : review.brand
        let brandPill = PillBadgeView(text: badgeText, tint: ThemeTokens.brandBlue)
        let topRow = NSStackView(views: [title, brandPill, NSView()])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8

        let colsStack = NSStackView()
        colsStack.orientation = .horizontal
        colsStack.distribution = .fillEqually
        colsStack.spacing = 8

        for bucket in review.buckets {
            let box = PanelUI.makeCard(radius: ThemeTokens.Radius.sm, borderAlpha: 0.08)
            let bTitle = NSTextField(labelWithString: bucket.bucketLabel)
            bTitle.font = .systemFont(ofSize: 12, weight: .semibold)
            bTitle.textColor = .secondaryLabelColor

            let mainValue: String = bucket.currentViews.map { PanelUI.formatMetricNumber($0) + " 播放" } ?? "暂无样本"
            let valLabel = NSTextField(labelWithString: mainValue)
            valLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .bold)

            let ratioText: String = {
                if let ratio = bucket.viewsRatio, let peer = bucket.peerTitle {
                    let pct = Int(((ratio - 1.0) * 100.0).rounded())
                    let sign = pct >= 0 ? "+" : ""
                    return String(format: "%.2fx (%@%d%%) 对比「%@」", ratio, sign, pct, String(peer.prefix(12)))
                }
                if let eng = bucket.currentEngagementRate {
                    return String(format: "互动率 %.1f%% · 尚无同龄对照", eng)
                }
                return "发布满对应时长后自动匹配"
            }()
            let subLabel = PanelUI.makeCaption(ratioText, size: 11)
            subLabel.lineBreakMode = .byTruncatingTail
            subLabel.maximumNumberOfLines = 2
            subLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)

            let inner = NSStackView(views: [bTitle, valLabel, subLabel])
            inner.orientation = .vertical
            inner.alignment = .leading
            inner.spacing = 3
            PanelUI.pin(inner, inside: box, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
            colsStack.addArrangedSubview(box)
        }

        let wrap = NSStackView(views: [topRow, colsStack])
        wrap.orientation = .vertical
        wrap.alignment = .leading
        wrap.spacing = 8
        topRow.widthAnchor.constraint(equalTo: wrap.widthAnchor).isActive = true
        colsStack.widthAnchor.constraint(equalTo: wrap.widthAnchor).isActive = true
        PanelUI.pin(wrap, inside: card, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        return card
    }
}
