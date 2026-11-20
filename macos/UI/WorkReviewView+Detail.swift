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
        metricsRow.alignment = .top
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

        previousCallout.orientation = .vertical
        previousCallout.alignment = .leading
        for view in [titleLabel, metaRow, metricsRow, stage, notesHeader, previousCallout, notes] as [NSView] {
            PanelUI.addFullWidthRow(view, to: detailStack)
        }
        detailStack.setCustomSpacing(6, after: titleLabel)
        detailStack.setCustomSpacing(22, after: stage)
        detailStack.setCustomSpacing(8, after: notesHeader)
        detailStack.setCustomSpacing(12, after: previousCallout)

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
        var published = PublishedWorkFormat.day(work.publishedAt)
        if let time = PublishedWorkFormat.time(work) { published += " " + time }
        var metaParts = [PanelUI.displayPlatformName(work.platform), work.brand, published + " 发布"]
        if let fetched = work.fetchedAt { metaParts.append("数据 \(AccountWorksSection.relative(fetched))更新") }
        let meta = PanelUI.makeInlineCaption(metaParts.joined(separator: " · "), size: 12, horizontalCompression: .defaultLow)
        meta.textColor = .secondaryLabelColor
        meta.toolTip = work.fetchedAt.map { "数字来自 \(PublishedWorkFormat.day($0)) 那次取数，平台上可能已经变了" }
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
        let comparison = WorkComparison.make(for: work, among: store.allPublishedWorks())
        for (label, value, delta) in tiles where value != nil || label == "播放" {
            let context = label == "播放" ? comparison.viewsLine(value) : comparison.rateLine(label)
            let tile = metricTile(label, value: value, delta: delta, context: context)
            metricsRow.addArrangedSubview(tile)
            // One wrapped tile makes the row taller; the others stretch to match instead of floating.
            if let first = metricsRow.arrangedSubviews.first, first !== tile { tile.heightAnchor.constraint(equalTo: first.heightAnchor).isActive = true }
        }
        renderPreviousCallout(for: work)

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

    /// Saves the notes on screen; false when they could not be saved (and are still only in the editors).
    @discardableResult
    func commitNotes() -> Bool {
        saveTimer?.cancel()
        saveTimer = nil
        guard let workID = loadedNoteWorkID else { return true }
        var note = store.workReview(workID: workID)
        let shortcomings = shortcomingsEditor.text, improvements = improvementsEditor.text
        guard note.shortcomings != shortcomings || note.improvements != improvements else {
            if savedLabel.stringValue == "正在输入…" { savedLabel.stringValue = "已保存" }
            return true
        }
        note.shortcomings = shortcomings
        note.improvements = improvements
        if store.saveWorkReview(note, workID: workID) {
            savedLabel.stringValue = "已保存"
            refreshRowBadge(workID)
            return true
        }
        savedLabel.stringValue = "没有保存成功，内容还在这里"
        return false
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
        let row = makeListRow(work)
        row.isSelectedRow = true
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
    /// Nothing has been shown yet: the first `show` must apply even for `nil`, or an unlinked work opens on a black
    /// player with 更换 / 取消关联 instead of the drop target.
    private var configured = false
    private var videoHeight: [NSLayoutConstraint] = []
    private var stripHeight: NSLayoutConstraint!
    private var fileRowBottom: NSLayoutConstraint!
    private var surfaceBottom: NSLayoutConstraint!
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
        glyph.symbolConfiguration = .init(pointSize: 26, weight: .light)
        glyph.contentTintColor = .tertiaryLabelColor
        let choose = PanelUI.makeActionButton("选择本地视频…", target: self, action: #selector(chooseTapped), prominent: true)
        // Without a video the stage is a slim strip — glyph, two lines, button — so the notes stay in view.
        let text = NSStackView(views: [hintTitle, hintSubtitle])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3
        hintSubtitle.lineBreakMode = .byTruncatingTail
        [glyph, text, NSView(), choose].forEach(dropHint.addArrangedSubview)
        dropHint.orientation = .horizontal
        dropHint.alignment = .centerY
        dropHint.spacing = 14

        let change = PanelUI.makeInlineButton("更换…", target: self, action: #selector(chooseTapped))
        let unlink = PanelUI.makeInlineButton("取消关联", target: self, action: #selector(unlinkTapped))
        let reveal = PanelUI.makeInlineButton("在访达中显示", target: self, action: #selector(revealTapped))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        fileLabel.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        [fileLabel, spacer, reveal, change, unlink].forEach(fileRow.addArrangedSubview)
        fileRow.alignment = .centerY
        fileRow.distribution = .fill
        fileRow.spacing = 10

        [surface, playerView, dropHint, fileRow].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        let ratio = surface.heightAnchor.constraint(equalTo: surface.widthAnchor, multiplier: 9.0 / 16.0)
        ratio.priority = .defaultHigh
        videoHeight = [ratio, surface.heightAnchor.constraint(lessThanOrEqualToConstant: 440),
                       surface.heightAnchor.constraint(greaterThanOrEqualToConstant: 200)]
        stripHeight = surface.heightAnchor.constraint(equalToConstant: 84)
        fileRowBottom = fileRow.bottomAnchor.constraint(equalTo: bottomAnchor)
        surfaceBottom = surface.bottomAnchor.constraint(equalTo: bottomAnchor)
        NSLayoutConstraint.activate(videoHeight + [
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            playerView.topAnchor.constraint(equalTo: surface.topAnchor),
            playerView.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            playerView.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            dropHint.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 20),
            dropHint.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -16),
            dropHint.centerYAnchor.constraint(equalTo: surface.centerYAnchor),
            fileRow.topAnchor.constraint(equalTo: surface.bottomAnchor, constant: 6),
            fileRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            fileRow.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isPlayingVideoForTest: Bool { !playerView.isHidden && playerView.player != nil }
    var hintTextForTest: String { hintTitle.stringValue }
    var showsFileRowForTest: Bool { !fileRow.isHidden }
    var isStripForTest: Bool { stripHeight.isActive }

    /// The 成片 row (更换 / 取消关联) only takes room when a file is linked; otherwise the stage ends at the surface.
    private func setFileRow(_ shown: Bool) {
        fileRow.isHidden = !shown
        if shown {
            surfaceBottom.isActive = false
            fileRowBottom.isActive = true
        } else {
            fileRowBottom.isActive = false
            surfaceBottom.isActive = true
        }
    }

    /// Full 16:9 while a video plays; a slim strip for the drop target or a missing file.
    private func setPlaying(_ playing: Bool) {
        playerView.isHidden = !playing
        dropHint.isHidden = playing
        if playing {
            stripHeight.isActive = false
            NSLayoutConstraint.activate(videoHeight)
        } else {
            NSLayoutConstraint.deactivate(videoHeight)
            stripHeight.isActive = true
        }
    }

    func show(path: String?, workID: String?, force: Bool = false) {
        guard force || !configured || path != shownPath || (path != nil && playerView.player == nil && FileManager.default.fileExists(atPath: path ?? "")) else { return }
        configured = true
        shownPath = path
        playerView.player?.pause()
        guard let path else {
            playerView.player = nil
            setPlaying(false)
            setFileRow(false)
            hintTitle.stringValue = "把本地成片拖到这里"
            hintSubtitle.stringValue = "关联后就在这里播放，边看边写复盘"
            return
        }
        setFileRow(true)
        let url = URL(fileURLWithPath: path)
        fileLabel.stringValue = "成片：" + url.lastPathComponent
        fileLabel.toolTip = path
        guard FileManager.default.fileExists(atPath: path) else {
            playerView.player = nil
            setPlaying(false)
            hintTitle.stringValue = "找不到「\(url.lastPathComponent)」"
            hintSubtitle.stringValue = "文件可能被移动或删除了。重新选一次，或把它拖到这里。"
            fileLabel.textColor = .systemOrange
            return
        }
        fileLabel.textColor = .secondaryLabelColor
        playerView.player = AVPlayer(url: url)
        setPlaying(true)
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
