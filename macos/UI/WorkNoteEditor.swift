import AppKit

/// One note field: a title, a row of starters (click one and it becomes the note's next line, cursor after it), then
/// an outlined text area with a placeholder. Starters that don't fit the width are dropped by the stack, not wrapped,
/// so nothing here resizes during layout.
final class WorkNoteEditor: NSView, NSTextViewDelegate {
    var onChange: (() -> Void)?
    var onEndEditing: (() -> Void)?
    let textView: NSTextView
    private let scroll: NSScrollView
    private let placeholder: NSTextField
    private(set) var starterTitles: [String] = []

    var text: String {
        get { textView.string }
        set { textView.string = newValue; placeholder.isHidden = !newValue.isEmpty }
    }

    init(title: String, placeholder text: String, starters: [String] = []) {
        (scroll, textView) = PanelUI.makeTextView(inset: NSSize(width: 6, height: 8), lineSpacing: 4, paragraphSpacing: 6)
        placeholder = PanelUI.makeCaption(text, size: 13)
        super.init(frame: .zero)
        let label = PanelUI.makeSectionTitle(title, size: 12.5)
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)   // under 「复盘笔记」, not a heading of its own
        let chips = NSStackView()
        chips.spacing = 14
        chips.distribution = .gravityAreas
        chips.alignment = .centerY
        chips.detachesHiddenViews = true
        for (index, starter) in starters.enumerated() {
            // Words to tap, in accent colour and unfilled: the verdict's badge is the page's one filled group.
            let chip = PillBadgeView(text: starter, tint: .controlAccentColor, textColor: .controlAccentColor)
            chip.onActivate = { [weak self] in self?.insertStarter(starter) }
            chip.toolTip = "写进笔记：「\(starter)」"
            chip.setAccessibilityLabel("插入「\(starter)」")
            chip.setAccessibilityRole(.button)
            chips.addView(chip, in: .leading)
            chips.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: Float(1000 - index * 10)), for: chip)
        }
        starterTitles = starters
        chips.setClippingResistancePriority(.defaultLow, for: .horizontal)
        chips.setHuggingPriority(.defaultLow, for: .horizontal)

        let field = ThemedLayerView()
        field.dynamicBackgroundProvider = { .textBackgroundColor }
        field.dynamicBorderProvider = { ThemeTokens.hairlineBorder }
        field.borderWidthValue = 1
        field.cornerRadiusValue = 8
        scroll.drawsBackground = false
        textView.delegate = self
        textView.setAccessibilityLabel(title)
        placeholder.textColor = .placeholderTextColor
        placeholder.maximumNumberOfLines = 2
        [label, chips, field, scroll, placeholder].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(label)
        addSubview(chips)
        addSubview(field)
        field.addSubview(scroll)
        field.addSubview(placeholder)
        let fieldTop = starters.isEmpty
            ? field.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6)
            : field.topAnchor.constraint(equalTo: chips.bottomAnchor, constant: 8)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            chips.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 7),
            chips.leadingAnchor.constraint(equalTo: leadingAnchor),
            chips.trailingAnchor.constraint(equalTo: trailingAnchor),
            fieldTop,
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 132),
            scroll.topAnchor.constraint(equalTo: field.topAnchor, constant: 1),
            scroll.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -1),
            scroll.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -1),
            placeholder.topAnchor.constraint(equalTo: field.topAnchor, constant: 9),
            placeholder.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 13),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: field.trailingAnchor, constant: -12),
        ])
        chips.isHidden = starters.isEmpty
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 「· 开头慢：」 on a line of its own at the end, then the cursor after it — a start to finish in your own words.
    func insertStarter(_ starter: String) {
        var current = textView.string
        while current.hasSuffix("\n\n") { current.removeLast() }
        let line = "· \(starter)："
        let joined = current.isEmpty ? line : (current.hasSuffix("\n") ? current : current + "\n") + line
        textView.string = joined
        placeholder.isHidden = true
        window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (joined as NSString).length, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
        onChange?()
    }

    func focus() {
        window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
    }

    func textDidChange(_ notification: Notification) {
        placeholder.isHidden = !textView.string.isEmpty
        onChange?()
    }

    func textDidEndEditing(_ notification: Notification) { onEndEditing?() }
}

/// 复盘 in three steps, ticked off as they're done: 对照数据 (always — the numbers are right below) · 回看成片 (optional;
/// done once a local cut is linked) · 写下不足和改法 (half done with one note, done with both). Steps 2 and 3 are
/// buttons: pick the video, or jump to the note that's still empty.
final class ReviewStepsView: NSStackView {
    enum State: Equatable { case todo, partial, done }

    var onPickVideo: (() -> Void)?
    var onWrite: (() -> Void)?
    private(set) var states: [State] = [.done, .todo, .todo]
    private var marks: [NSTextField] = []
    private var labels: [NSTextField] = []

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = 6
        let titles = ["对照数据", "回看成片（可选）", "写下不足和改法"]
        for (index, title) in titles.enumerated() {
            let mark = NSTextField(labelWithString: "")
            mark.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            mark.alignment = .center
            mark.widthAnchor.constraint(equalToConstant: 16).isActive = true
            let label = NSTextField(labelWithString: title)
            label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.init(260 - Float(index)), for: .horizontal)
            label.setContentHuggingPriority(.required, for: .horizontal)
            let step = NSStackView(views: [mark, label])
            step.setContentHuggingPriority(.required, for: .horizontal)
            step.spacing = 4
            step.alignment = .centerY
            if index > 0 {
                let click = NSClickGestureRecognizer(target: self, action: index == 1 ? #selector(pickTapped) : #selector(writeTapped))
                step.addGestureRecognizer(click)
                step.toolTip = index == 1 ? "选这条视频的本地成片，在下面播放" : "去写复盘笔记"
                let arrow = NSTextField(labelWithString: "›")
                arrow.textColor = .tertiaryLabelColor
                arrow.font = NSFont.systemFont(ofSize: 13, weight: .medium)
                addArrangedSubview(arrow)
            }
            addArrangedSubview(step)
            marks.append(mark)
            labels.append(label)
        }
        let rest = NSView()
        rest.setContentHuggingPriority(.init(1), for: .horizontal)
        addArrangedSubview(rest)
        distribution = .fill
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        render()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func update(videoLinked: Bool, notesFilled: Int) {
        let next: [State] = [.done, videoLinked ? .done : .todo, notesFilled >= 2 ? .done : notesFilled == 1 ? .partial : .todo]
        guard next != states else { return }   // called per keystroke: only touch the labels when a step changes
        let previous = states
        states = next
        render(previous: previous)
    }

    private func render(previous: [State]? = nil) {
        for (index, state) in states.enumerated() {
            let mark = marks[index], label = labels[index]
            let changed = previous != nil && previous?[index] != state
            switch state {
            case .done:
                mark.stringValue = "✓"
                mark.textColor = .systemGreen
                label.textColor = .secondaryLabelColor
            case .partial:
                mark.stringValue = "◐"
                mark.textColor = .controlAccentColor
                label.textColor = .labelColor
            case .todo:
                mark.stringValue = "\(index + 1)"
                mark.textColor = .controlAccentColor
                label.textColor = .labelColor
            }
            if changed, window != nil {
                Motion.pop(mark, from: 0.65)
                Motion.crossfade(label, duration: Motion.quick, key: "step.label.\(index)")
            }
        }
        let words = ["对照数据", "回看成片", "写笔记"]
        setAccessibilityLabel(zip(words, states).map { "\($0)\($1 == .done ? "已完成" : $1 == .partial ? "写了一半" : "未完成")" }.joined(separator: "，"))
    }

    override func resetCursorRects() {
        for view in arrangedSubviews.dropFirst() where view is NSStackView { addCursorRect(view.frame, cursor: .pointingHand) }
    }

    @objc private func pickTapped() {
        if let step = marks[1].superview { Motion.pop(step, from: 0.95) }
        onPickVideo?()
    }
    @objc private func writeTapped() {
        if let step = marks[2].superview { Motion.pop(step, from: 0.95) }
        onWrite?()
    }
}
