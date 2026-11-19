import AppKit
import AVKit
import UniformTypeIdentifiers

extension WorkReviewView {
    func buildDetail() {
        titleLabel.font = NSFont.systemFont(ofSize: 20, weight: .semibold)
        titleLabel.maximumNumberOfLines = 3
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        metaRow.alignment = .centerY
        metaRow.spacing = 8
        metricsRow.distribution = .fillEqually
        metricsRow.spacing = ThemeTokens.Spacing.sm

        let notesTitle = PanelUI.makeSectionTitle("复盘笔记", size: 15)
        savedLabel.textColor = .tertiaryLabelColor
        let notesHeader = NSStackView(views: [notesTitle, NSView(), savedLabel])
        notesHeader.alignment = .firstBaseline
        let notes = NSStackView(views: [shortcomingsEditor, improvementsEditor])
        notes.distribution = .fillEqually
        notes.spacing = ThemeTokens.Spacing.md
        notes.alignment = .top
        for editor in [shortcomingsEditor, improvementsEditor] {
            editor.onChange = { [weak self] in self?.notesChanged() }
            editor.onEndEditing = { [weak self] in self?.commitNotes() }
        }

        for view in [titleLabel, metaRow, metricsRow, stage, notesHeader, notes] as [NSView] {
            PanelUI.addFullWidthRow(view, to: detailStack)
        }
        detailStack.setCustomSpacing(6, after: titleLabel)
        detailStack.setCustomSpacing(22, after: stage)
        detailStack.setCustomSpacing(8, after: notesHeader)

        let empty = PanelUI.makeEmptyState(symbol: "play.rectangle", brand: .insights, title: "选一条已发布的视频",
                                           subtitle: "左边是各账号发过的视频。选一条，关联本地成片，边看边写哪里不足、下次怎么改。")
        empty.translatesAutoresizingMaskIntoConstraints = false
        detailEmptyView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detailEmptyView)
        PanelUI.pin(empty, inside: detailEmptyView, insets: NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 24))
        NSLayoutConstraint.activate([
            detailEmptyView.leadingAnchor.constraint(equalTo: detailScroll.leadingAnchor),
            detailEmptyView.trailingAnchor.constraint(equalTo: detailScroll.trailingAnchor),
            detailEmptyView.centerYAnchor.constraint(equalTo: detailScroll.centerYAnchor, constant: -40),
        ])
    }

    var selectedWork: PublishedWork? { selectedWorkID.flatMap(store.publishedWork(id:)) }

    func renderDetail() {
        guard let work = selectedWork else {
            detailScroll.isHidden = true
            detailEmptyView.isHidden = false
            stage.show(path: nil, workID: nil)
            loadedNoteWorkID = nil
            return
        }
        detailScroll.isHidden = false
        detailEmptyView.isHidden = true
        titleLabel.stringValue = work.title
        titleLabel.toolTip = work.title

        metaRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let account = store.account(byID: work.accountID) {
            metaRow.addArrangedSubview(BrandAvatarView.forAccount(account, store: store, diameter: 22))
        }
        let meta = PanelUI.makeInlineCaption("\(PanelUI.displayPlatformName(work.platform)) · \(work.brand) · \(PublishedWorkFormat.day(work.publishedAt))发布",
                                             size: 12, horizontalCompression: .defaultLow)
        meta.textColor = .secondaryLabelColor
        metaRow.addArrangedSubview(meta)
        metaRow.addArrangedSubview(NSView())
        if work.url.flatMap(URL.init(string:)) != nil {
            let open = PanelUI.makeInlineButton("在平台打开 ↗", target: self, action: #selector(openOnPlatform))
            metaRow.addArrangedSubview(open)
        }

        metricsRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let tiles: [(String, Int?, String?)] = [
            ("播放", work.views, PublishedWorkFormat.signed(work.viewsDelta)), ("赞", work.likes, nil), ("评论", work.comments, nil),
            ("分享", work.shares, nil), ("收藏", work.collects, nil),
        ]
        for (label, value, delta) in tiles where value != nil || label == "播放" {
            metricsRow.addArrangedSubview(Self.metricTile(label, value: value, delta: delta))
        }

        let note = store.workReview(workID: work.id)
        stage.show(path: note.localVideoPath, workID: work.id)
        if loadedNoteWorkID != work.id {
            saveTimer?.cancel()
            loadedNoteWorkID = work.id
            shortcomingsEditor.text = note.shortcomings
            improvementsEditor.text = note.improvements
            savedLabel.stringValue = note.updatedAt.map { "上次保存 " + AccountWorksSection.relative($0) } ?? ""
        }
    }

    private static func metricTile(_ label: String, value: Int?, delta: String?) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        let title = PanelUI.makeCaption(label, size: 11)
        let number = NSTextField(labelWithString: value.map { PanelUI.formatMetricNumber($0, compact: true) } ?? "—")
        number.font = NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        number.toolTip = value.map { PanelUI.formatMetricNumber($0) }
        var views: [NSView] = [title, number]
        if let delta {
            let change = PanelUI.makeInlineCaption("比上次 \(delta)", size: 11)
            change.textColor = .systemOrange
            views.append(change)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        PanelUI.pin(stack, inside: card, insets: NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 12))
        return card
    }

    @objc private func openOnPlatform() {
        guard let url = selectedWork?.url.flatMap(URL.init(string:)), ["https", "http"].contains(url.scheme ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Notes

    func notesChanged() {
        savedLabel.stringValue = "正在输入…"
        saveTimer?.cancel()
        saveTimer = PanelUI.feedbackTimer(after: .milliseconds(800)) { [weak self] in self?.commitNotes() }
    }

    func commitNotes() {
        saveTimer?.cancel()
        saveTimer = nil
        guard let workID = loadedNoteWorkID else { return }
        var note = store.workReview(workID: workID)
        let shortcomings = shortcomingsEditor.text, improvements = improvementsEditor.text
        guard note.shortcomings != shortcomings || note.improvements != improvements else {
            if savedLabel.stringValue == "正在输入…" { savedLabel.stringValue = "已保存" }
            return
        }
        note.shortcomings = shortcomings
        note.improvements = improvements
        if store.saveWorkReview(note, workID: workID) {
            savedLabel.stringValue = "已保存"
            refreshRowBadge(workID)
        } else {
            savedLabel.stringValue = "没有保存成功，内容还在这里"
        }
    }

    func linkVideo(_ url: URL?) {
        guard let workID = selectedWorkID else { return }
        commitNotes()
        var note = store.workReview(workID: workID)
        note.localVideoPath = url?.path
        if store.saveWorkReview(note, workID: workID) {
            stage.show(path: note.localVideoPath, workID: workID, force: true)
            refreshRowBadge(workID)
        }
    }

    private func refreshRowBadge(_ workID: String) {
        guard let index = listRows.firstIndex(where: { $0.work.id == workID }),
              let work = store.publishedWork(id: workID), work.hasReview != listRows[index].work.hasReview else { return }
        let row = PublishedWorkRow(work: work, showsAccount: true, store: store, compact: true)
        row.isSelectedRow = true
        row.onActivate = { [weak self] in self?.select(workID: workID) }
        let old = listRows[index]
        guard let stack = old.superview as? NSStackView, let position = stack.arrangedSubviews.firstIndex(of: old) else { return }
        stack.removeArrangedSubview(old)
        old.removeFromSuperview()
        stack.insertArrangedSubview(row, at: position)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -(stack.edgeInsets.left + stack.edgeInsets.right)).isActive = true
        listRows[index] = row
    }
}

/// The 16:9 stage: plays the linked local cut; without one, a drop target with 「选择本地视频…」.
final class WorkVideoStage: NSView {
    private weak var owner: WorkReviewView?
    let playerView = AVPlayerView()
    private let dropHint = NSStackView()
    private let hintTitle = NSTextField(labelWithString: "把本地成片拖到这里")
    private let hintSubtitle = PanelUI.makeInlineCaption("关联后就在这里播放，边看边写复盘", size: 12, horizontalCompression: .defaultLow)
    private let fileRow = NSStackView()
    private let fileLabel = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .defaultLow)
    private let surface = ThemedLayerView()
    private var shownPath: String?
    private var dragging = false { didSet { updateSurface() } }
    static let videoTypes: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .video]

    init(owner: WorkReviewView) {
        self.owner = owner
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("work-review.stage")
        surface.cornerRadiusValue = ThemeTokens.Radius.lg
        surface.borderWidthValue = 1
        updateSurface()
        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = true
        playerView.wantsLayer = true
        playerView.layer?.cornerRadius = ThemeTokens.Radius.lg
        playerView.layer?.masksToBounds = true

        hintTitle.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let glyph = NSImageView(image: NSImage(systemSymbolName: "film.stack", accessibilityDescription: nil) ?? NSImage())
        glyph.symbolConfiguration = .init(pointSize: 30, weight: .light)
        glyph.contentTintColor = .tertiaryLabelColor
        let choose = PanelUI.makeActionButton("选择本地视频…", target: self, action: #selector(chooseTapped), prominent: true)
        [glyph, hintTitle, hintSubtitle, choose].forEach(dropHint.addArrangedSubview)
        dropHint.orientation = .vertical
        dropHint.alignment = .centerX
        dropHint.spacing = 8
        dropHint.setCustomSpacing(14, after: hintSubtitle)

        let change = PanelUI.makeInlineButton("更换…", target: self, action: #selector(chooseTapped))
        let unlink = PanelUI.makeInlineButton("取消关联", target: self, action: #selector(unlinkTapped))
        let reveal = PanelUI.makeInlineButton("在访达中显示", target: self, action: #selector(revealTapped))
        [fileLabel, NSView(), reveal, change, unlink].forEach(fileRow.addArrangedSubview)
        fileRow.alignment = .centerY
        fileRow.spacing = 10

        [surface, playerView, dropHint, fileRow].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        let ratio = surface.heightAnchor.constraint(equalTo: surface.widthAnchor, multiplier: 9.0 / 16.0)
        ratio.priority = .defaultHigh
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            ratio,
            surface.heightAnchor.constraint(lessThanOrEqualToConstant: 440),
            surface.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
            playerView.topAnchor.constraint(equalTo: surface.topAnchor),
            playerView.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            playerView.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            dropHint.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
            dropHint.centerYAnchor.constraint(equalTo: surface.centerYAnchor),
            dropHint.widthAnchor.constraint(lessThanOrEqualTo: surface.widthAnchor, constant: -32),
            fileRow.topAnchor.constraint(equalTo: surface.bottomAnchor, constant: 6),
            fileRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            fileRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            fileRow.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isPlayingVideoForTest: Bool { !playerView.isHidden && playerView.player != nil }
    var hintTextForTest: String { hintTitle.stringValue }

    func show(path: String?, workID: String?, force: Bool = false) {
        guard force || path != shownPath || (path != nil && playerView.player == nil && FileManager.default.fileExists(atPath: path ?? "")) else { return }
        shownPath = path
        playerView.player?.pause()
        guard let path else {
            playerView.player = nil
            playerView.isHidden = true
            dropHint.isHidden = false
            fileRow.isHidden = true
            hintTitle.stringValue = "把本地成片拖到这里"
            hintSubtitle.stringValue = "关联后就在这里播放，边看边写复盘"
            return
        }
        fileRow.isHidden = false
        let url = URL(fileURLWithPath: path)
        fileLabel.stringValue = "成片：" + url.lastPathComponent
        fileLabel.toolTip = path
        guard FileManager.default.fileExists(atPath: path) else {
            playerView.player = nil
            playerView.isHidden = true
            dropHint.isHidden = false
            hintTitle.stringValue = "找不到「\(url.lastPathComponent)」"
            hintSubtitle.stringValue = "文件可能被移动或删除了。重新选一次，或把它拖到这里。"
            fileLabel.textColor = .systemOrange
            return
        }
        fileLabel.textColor = .secondaryLabelColor
        playerView.player = AVPlayer(url: url)
        playerView.isHidden = false
        dropHint.isHidden = true
    }

    func stop() { playerView.player?.pause() }

    private func updateSurface() {
        let active = dragging
        surface.dynamicBackgroundProvider = { active ? NSColor.controlAccentColor.withAlphaComponent(0.10) : ThemeTokens.cardSurface }
        surface.dynamicBorderProvider = { active ? NSColor.controlAccentColor : ThemeTokens.hairlineBorder }
    }

    @objc private func chooseTapped() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.videoTypes
        panel.allowsMultipleSelection = false
        panel.message = "选这条视频的本地成片"
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK, let url = panel.url { self?.owner?.linkVideo(url) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    @objc private func unlinkTapped() { owner?.linkVideo(nil) }
    @objc private func revealTapped() {
        guard let shownPath, FileManager.default.fileExists(atPath: shownPath) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: shownPath)])
    }

    private func videoURL(_ info: NSDraggingInfo) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true,
                                                            .urlReadingContentsConformToTypes: Self.videoTypes.map(\.identifier)]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard owner?.selectedWorkID != nil, videoURL(sender) != nil else { return [] }
        dragging = true
        return .link
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dragging = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragging = false
        guard let url = videoURL(sender) else { return false }
        owner?.linkVideo(url)
        return true
    }
}

/// One note field: a small title, then an outlined, growing text area with a placeholder.
final class WorkNoteEditor: NSView, NSTextViewDelegate {
    var onChange: (() -> Void)?
    var onEndEditing: (() -> Void)?
    let textView: NSTextView
    private let scroll: NSScrollView
    private let placeholder: NSTextField

    var text: String {
        get { textView.string }
        set { textView.string = newValue; placeholder.isHidden = !newValue.isEmpty }
    }

    init(title: String, placeholder text: String) {
        (scroll, textView) = PanelUI.makeTextView(inset: NSSize(width: 6, height: 8), lineSpacing: 4, paragraphSpacing: 6)
        placeholder = PanelUI.makeCaption(text, size: 13)
        super.init(frame: .zero)
        let label = PanelUI.makeSectionTitle(title, size: 12)
        label.textColor = .secondaryLabelColor
        let field = ThemedLayerView()
        field.dynamicBackgroundProvider = { .textBackgroundColor }
        field.dynamicBorderProvider = { ThemeTokens.hairlineBorder }
        field.borderWidthValue = 1
        field.cornerRadiusValue = 8
        scroll.drawsBackground = false
        textView.delegate = self
        textView.setAccessibilityLabel(title)
        placeholder.textColor = .placeholderTextColor
        [label, field, scroll, placeholder].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(label)
        addSubview(field)
        field.addSubview(scroll)
        field.addSubview(placeholder)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            field.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
            scroll.topAnchor.constraint(equalTo: field.topAnchor, constant: 1),
            scroll.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -1),
            scroll.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -1),
            placeholder.topAnchor.constraint(equalTo: field.topAnchor, constant: 9),
            placeholder.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 13),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: field.trailingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func textDidChange(_ notification: Notification) {
        placeholder.isHidden = !textView.string.isEmpty
        onChange?()
    }

    func textDidEndEditing(_ notification: Notification) { onEndEditing?() }
}
