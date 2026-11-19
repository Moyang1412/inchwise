import AppKit

private final class PipelineNodeButton: NSButton {
    var onMove: ((Int) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onMove?(-1)
        case 124: onMove?(1)
        case 36, 76: performClick(nil)
        default: super.keyDown(with: event)
        }
    }
}

final class ContentPipelineBar: NSView {
    var onSelectStage: ((PipelineStage) -> Void)?
    var onNextAction: ((PipelineAction) -> Void)?
    private(set) var currentStage: PipelineStage?
    private var reviewDetail = ""
    private var currentAction: PipelineAction?
    private var currentItemID: String?
    /// Test hook: the stage that last played the advance bounce.
    private(set) var lastCelebratedStage: PipelineStage?
    private var buttons: [PipelineNodeButton] = []
    private let nextButton = NSButton(title: "", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("内容阶段")
        let stages = NSStackView()
        stages.orientation = .horizontal
        stages.spacing = 1
        stages.alignment = .centerY
        for stage in PipelineStage.allCases {
            if !buttons.isEmpty {
                let connector = ThemedLayerView()
                connector.dynamicBackgroundProvider = { .separatorColor }
                stages.addArrangedSubview(connector)
                NSLayoutConstraint.activate([
                    connector.heightAnchor.constraint(equalToConstant: 1),
                    connector.widthAnchor.constraint(equalToConstant: 6),
                ])
            }
            let node = PipelineNodeButton(title: stage.title, target: self, action: #selector(selectStage(_:)))
            node.tag = stage.rawValue
            node.isBordered = false
            node.focusRingType = .default
            node.onMove = { [weak self] offset in self?.moveFocus(from: stage.rawValue, by: offset) }
            stages.addArrangedSubview(node)
            NSLayoutConstraint.activate([
                node.widthAnchor.constraint(equalToConstant: 42),
                node.heightAnchor.constraint(equalToConstant: 24),
            ])
            buttons.append(node)
        }

        nextButton.target = self
        nextButton.action = #selector(activateNext)
        nextButton.isBordered = false
        nextButton.alignment = .right
        nextButton.font = ThemeTokens.Typography.secondary
        nextButton.lineBreakMode = .byTruncatingTail
        nextButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let content = NSStackView(views: [stages, NSView(), nextButton])
        content.orientation = .horizontal
        content.spacing = 8
        content.alignment = .centerY
        let divider = ThemedLayerView()
        divider.dynamicBackgroundProvider = { .separatorColor }
        content.translatesAutoresizingMaskIntoConstraints = false
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        addSubview(divider)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            nextButton.heightAnchor.constraint(equalToConstant: 24),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 0.5),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(stage: PipelineStage, action: PipelineAction, reviewDetail: String, itemID: String? = nil) {
        // Only the moment the same item moves forward earns the bounce — not loading, not switching items.
        let advanced = itemID != nil && itemID == currentItemID && (currentStage.map { stage > $0 } ?? false)
        currentItemID = itemID
        if currentStage != stage || self.reviewDetail != reviewDetail {
            self.reviewDetail = reviewDetail
            currentStage = stage
            for (nodeStage, button) in zip(PipelineStage.allCases, buttons) {
                let current = nodeStage == stage
                let reached = nodeStage <= stage
                let state = current ? "当前阶段" : reached ? "已到达" : "未到达"
                let dotColor: NSColor = current ? .controlAccentColor : reached ? .secondaryLabelColor : .tertiaryLabelColor
                let textColor: NSColor = current ? .labelColor : reached ? .secondaryLabelColor : .tertiaryLabelColor
                let title = NSMutableAttributedString(string: reached ? "● " : "○ ", attributes: [
                    .font: NSFont.systemFont(ofSize: 8),
                    .foregroundColor: dotColor,
                ])
                title.append(NSAttributedString(string: nodeStage.title, attributes: [
                    .font: current ? ThemeTokens.Typography.currentStage : ThemeTokens.Typography.caption,
                    .foregroundColor: textColor,
                ]))
                button.attributedTitle = title
                button.setAccessibilityLabel("\(nodeStage.title)，\(state)")
                let navigation = "\(state) · 前往\(nodeStage.workspaceMode.title)"
                let tip = nodeStage == .review ? "\(navigation)\n\(reviewDetail)" : navigation
                button.toolTip = tip
                button.setAccessibilityHelp(tip)
            }
        }
        if currentAction?.title != action.title || currentAction?.detail != action.detail {
            let title = "下一步：\(action.title)"
            nextButton.attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: NSColor.controlAccentColor,
                .font: ThemeTokens.Typography.secondary,
            ])
            nextButton.alignment = .right
            nextButton.toolTip = [title, action.detail].compactMap { $0 }.joined(separator: "\n")
            nextButton.setAccessibilityLabel(title)
        }
        currentAction = action
        if advanced { celebrate(stage) }
    }

    /// 1.0 → 1.25 → 1.0 over 180 ms on the newly lit node's dot-and-label. Skipped under Reduce Motion.
    private func celebrate(_ stage: PipelineStage) {
        lastCelebratedStage = stage
        let duration = Motion.duration(Motion.reveal)
        guard duration > 0, buttons.indices.contains(stage.rawValue) else { return }
        let button = buttons[stage.rawValue]
        button.wantsLayer = true
        guard let layer = button.layer else { return }
        // Scale about the centre without touching anchorPoint (AppKit owns the layer geometry).
        func scaled(_ factor: CGFloat) -> NSValue {
            let cx = layer.bounds.midX, cy = layer.bounds.midY
            var t = CATransform3DMakeTranslation(cx, cy, 0)
            t = CATransform3DScale(t, factor, factor, 1)
            t = CATransform3DTranslate(t, -cx, -cy, 0)
            return NSValue(caTransform3D: t)
        }
        let pulse = CAKeyframeAnimation(keyPath: "transform")
        pulse.values = [scaled(1), scaled(1.25), scaled(1)]
        pulse.keyTimes = [0, 0.45, 1]
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        pulse.duration = duration
        layer.add(pulse, forKey: "advance")
    }

    func stageButton(_ stage: PipelineStage) -> NSButton { buttons[stage.rawValue] }

    private func moveFocus(from index: Int, by offset: Int) {
        let next = index + offset
        guard buttons.indices.contains(next) else { return }
        window?.makeFirstResponder(buttons[next])
    }

    @objc private func selectStage(_ button: NSButton) {
        guard let stage = PipelineStage(rawValue: button.tag) else { return }
        onSelectStage?(stage)
    }

    @objc private func activateNext() {
        if let currentAction { onNextAction?(currentAction) }
    }
}
