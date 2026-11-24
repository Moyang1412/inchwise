import AppKit
import AVKit
import UniformTypeIdentifiers

extension WorkReviewView {
    func buildDetail() {
        // A heading, not a banner: the list beside it already says which video this is.
        titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        titleLabel.maximumNumberOfLines = 2
        captionLabel.font = NSFont.systemFont(ofSize: 12)
        captionLabel.textColor = .secondaryLabelColor
        captionLabel.maximumNumberOfLines = 2
        captionLabel.lineBreakMode = .byTruncatingTail
        captionLabel.cell?.truncatesLastVisibleLine = true
        captionLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        metaRow.alignment = .centerY
        metaRow.spacing = 8
        metricsRow.distribution = .fillEqually
        metricsRow.alignment = .top
        metricsRow.spacing = ThemeTokens.Spacing.sm

        let notesTitle = PanelUI.makeSectionTitle("复盘笔记", size: 15)
        verdictHost.orientation = .vertical
        verdictHost.alignment = .leading
        growthHost.orientation = .vertical
        growthHost.alignment = .leading
        stepsView.onPickVideo = { [weak self] in self?.stage.chooseVideo() }
        stepsView.onWrite = { [weak self] in
            guard let self else { return }
            let empty = self.shortcomingsEditor.text.isEmpty ? self.shortcomingsEditor : self.improvementsEditor
            empty.focus()
            // In the editor's own coordinates: its frame is in the notes row, not in the scroll view's document.
            empty.scrollToVisible(empty.bounds.insetBy(dx: 0, dy: -40))
        }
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
        buildCommentsSection()
        for view in [titleLabel, metaRow, captionLabel, stepsView, verdictHost, metricsRow, growthHost, stage, commentsHost, notesHeader, previousCallout, notes] as [NSView] {
            PanelUI.addFullWidthRow(view, to: detailStack)
        }
        detailStack.setCustomSpacing(6, after: titleLabel)
        detailStack.setCustomSpacing(16, after: metaRow)
        detailStack.setCustomSpacing(16, after: captionLabel)
        detailStack.setCustomSpacing(10, after: verdictHost)
        detailStack.setCustomSpacing(20, after: metricsRow)
        detailStack.setCustomSpacing(24, after: growthHost)
        detailStack.setCustomSpacing(24, after: stage)
        detailStack.setCustomSpacing(24, after: commentsHost)
        detailStack.setCustomSpacing(8, after: notesHeader)
        detailStack.setCustomSpacing(12, after: previousCallout)

        let empty = PanelUI.makeEmptyState(symbol: "checklist", brand: .insights, art: .review, title: "选一条视频开始复盘",
                                           subtitle: "左边是各账号发过的视频，空心圈是还没复盘的。每条三步：对照数据、回看成片、写下哪里不足和下次怎么改。")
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
        let caption = work.caption.map { $0.split(whereSeparator: \.isNewline).joined(separator: "  ") }
        captionLabel.stringValue = caption ?? ""
        captionLabel.toolTip = work.caption
        captionLabel.isHidden = caption == nil
        detailStack.setCustomSpacing(caption == nil ? 16 : 8, after: metaRow)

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
        verdictHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let verdict = makeVerdictCard(for: work, comparison: comparison)
        verdictHost.addArrangedSubview(verdict)
        verdict.widthAnchor.constraint(equalTo: verdictHost.widthAnchor).isActive = true
        // 播放 always has a tile (「—」 until fetched) except where the platform keeps it private and 赞 leads instead.
        for (label, value, delta) in tiles where value != nil || (label == "播放" && comparison.basis == "播放") {
            let context = label == comparison.basis ? comparison.rankLine() : comparison.rateLine(label)
            let tile = metricTile(label, value: value, delta: delta, context: context)
            metricsRow.addArrangedSubview(tile)
            // One wrapped tile makes the row taller; the others stretch to match instead of floating.
            if let first = metricsRow.arrangedSubviews.first, first !== tile { tile.heightAnchor.constraint(equalTo: first.heightAnchor).isActive = true }
        }
        renderGrowth(for: work)
        renderPreviousCallout(for: work)
        renderComments(for: work, ifChanged: true)

        let note = store.workReview(workID: work.id)
        stage.show(path: note.localVideoPath, workID: work.id)
        // Another work, or this one with nothing typed since the last load/save: show what's stored (it may have
        // changed underneath — a restored backup, another window). Text being typed is left alone.
        let stored = (shortcomings: note.shortcomings, improvements: note.improvements)
        if loadedNoteWorkID != work.id || (!hasUnsavedNotes && stored != noteBaseline) {
            saveTimer?.cancel()
            loadedNoteWorkID = work.id
            noteBaseline = stored
            if shortcomingsEditor.text != stored.shortcomings { shortcomingsEditor.text = stored.shortcomings }
            if improvementsEditor.text != stored.improvements { improvementsEditor.text = stored.improvements }
            setSavedStatus(note.updatedAt.map { "上次保存 " + AccountWorksSection.relative($0) } ?? "")
        }
        updateSteps(checkingVideo: true)
    }

    func setSavedStatus(_ text: String, tone: NSColor = .tertiaryLabelColor, animated: Bool = false) {
        if animated, window != nil, savedLabel.stringValue != text {
            Motion.crossfade(savedLabel, duration: Motion.quick, key: "review.saved")
        }
        savedLabel.stringValue = text
        savedLabel.textColor = tone
    }

    /// The three steps' ticks, from what's on screen now (the notes as typed, not only as saved).
    func updateSteps(checkingVideo: Bool = false) {
        if checkingVideo {
            let path = selectedWorkID.flatMap { store.workReview(workID: $0).localVideoPath }
            linkedVideoExists = path.map(FileManager.default.fileExists(atPath:)) ?? false
        }
        let filled = [shortcomingsEditor.text, improvementsEditor.text]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        stepsView.update(videoLinked: linkedVideoExists, notesFilled: filled)
    }

    @objc private func openOnPlatform() {
        guard let url = selectedWork?.url.flatMap(URL.init(string:)), ["https", "http"].contains(url.scheme ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Notes

    func notesChanged() {
        updateSteps()
        setSavedStatus("正在输入…")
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
        guard hasUnsavedNotes, note.shortcomings != shortcomings || note.improvements != improvements else {
            noteBaseline = (shortcomings, improvements)
            if savedLabel.stringValue == "正在输入…" { setSavedStatus("已保存 ✓", tone: .secondaryLabelColor, animated: true) }
            return true
        }
        note.shortcomings = shortcomings
        note.improvements = improvements
        let wasReviewed = store.publishedWork(id: workID)?.hasReview ?? true
        if store.saveWorkReview(note, workID: workID) {
            noteBaseline = (shortcomings, improvements)
            setSavedStatus("已保存 ✓", tone: .systemGreen, animated: true)
            refreshRowBadge(workID, justReviewed: !wasReviewed)
            updateSteps()
            return true
        }
        setSavedStatus("没有保存成功，内容还在这里", tone: .systemOrange, animated: true)
        return false
    }

    /// The editors hold text that isn't saved yet.
    var hasUnsavedNotes: Bool {
        loadedNoteWorkID != nil && (shortcomingsEditor.text, improvementsEditor.text) != noteBaseline
    }

    /// 「放弃改动」 when quitting after a failed save: back to the saved notes, and no timer to write them later.
    func discardPendingNotes() {
        saveTimer?.cancel()
        saveTimer = nil
        guard let workID = loadedNoteWorkID else { return }
        let note = store.workReview(workID: workID)
        noteBaseline = (note.shortcomings, note.improvements)
        shortcomingsEditor.text = note.shortcomings
        improvementsEditor.text = note.improvements
        updateSteps()
    }

    func linkVideo(_ url: URL?) {
        guard let workID = selectedWorkID else { return }
        commitNotes()
        var note = store.workReview(workID: workID)
        note.localVideoPath = url?.path
        let wasReviewed = store.publishedWork(id: workID)?.hasReview ?? true
        if store.saveWorkReview(note, workID: workID) {
            stage.show(path: note.localVideoPath, workID: workID, force: true)
            refreshRowBadge(workID, justReviewed: !wasReviewed)
        }
        updateSteps(checkingVideo: true)
    }

    /// The row's ring turns into a check (or back) and the column's 「已复盘」 count follows, without rebuilding the list.
    /// `justReviewed`: this save is what made it reviewed, so the check draws itself (whichever row shows it now — the
    /// save may already have rebuilt the list).
    private func refreshRowBadge(_ workID: String, justReviewed: Bool = false) {
        guard let row = listRows.first(where: { $0.work.id == workID }), let work = store.publishedWork(id: workID) else { return }
        row.setReviewed(work.hasReview, celebrate: justReviewed)
        if justReviewed, work.hasReview { celebrating = (workID, Date().addingTimeInterval(1)) }
        updateProgress()
        // One burst per review: a few pieces off the check, or for the last one written up a proper one from the progress bar.
        guard justReviewed, work.hasReview else { return }
        if !brandWorks.isEmpty, brandWorks.allSatisfy({ $0.hasReview }) {
            Motion.confetti(from: progressBar, pieces: 34, spread: 1.2)
        } else {
            row.throwConfetti()
        }
    }
}

/// The 16:9 stage: plays the linked local cut; without one, a drop target with 「选择本地视频…」.
final class WorkVideoStage: NSView {
    private weak var owner: WorkReviewView?
    let playerView = AVPlayerView()
    private let dropHint = NSStackView()
    private let hintTitle = NSTextField(labelWithString: "把本地成片拖到这里")
    private let hintSubtitle = PanelUI.makeInlineCaption("可选：关联后在这里播放，边看边写", size: 11.5, horizontalCompression: .defaultLow)
    private let fileRow = NSStackView()
    private let fileLabel = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .defaultLow)
    private let surface = ThemedLayerView()
    private var shownPath: String?
    /// Nothing has been shown yet: the first `show` must apply even for `nil`, or an unlinked work opens on a black
    /// player with 更换 / 取消关联 instead of the drop target.
    private var configured = false
    private var shownWorkID: String?
    private var videoHeight: [NSLayoutConstraint] = []
    private var stripHeight: NSLayoutConstraint!
    private var fileRowBottom: NSLayoutConstraint!
    private var surfaceBottom: NSLayoutConstraint!
    private var dragging = false { didSet { if dragging != oldValue { updateSurface(animated: true) } } }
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

        hintTitle.font = ThemeTokens.Typography.listTitle
        let glyph = NSImageView(image: NSImage(systemSymbolName: "play.rectangle.on.rectangle", accessibilityDescription: nil) ?? NSImage())
        glyph.symbolConfiguration = .init(pointSize: 18, weight: .regular)
        glyph.contentTintColor = .secondaryLabelColor
        let choose = PanelUI.makeInlineButton("选择本地视频…", target: self, action: #selector(chooseTapped))
        // Without a video the stage is a slim strip — glyph, two lines, button — so the notes stay in view.
        let text = NSStackView(views: [hintTitle, hintSubtitle])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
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
        stripHeight = surface.heightAnchor.constraint(equalToConstant: 54)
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
        if configured, window != nil, playerView.isHidden == playing {
            Motion.crossfade(self, duration: Motion.reveal, key: "stage.mode")
        }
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
        // Same work, same file, and the player matches whether the file is there: nothing to do. Another work with
        // the same cut starts from the top, and a file that has appeared or gone since flips the stage.
        let onDisk = path.map(FileManager.default.fileExists(atPath:)) ?? false
        guard force || !configured || path != shownPath || workID != shownWorkID || (path != nil && (playerView.player != nil) != onDisk) else { return }
        configured = true
        shownPath = path
        shownWorkID = workID
        playerView.player?.pause()
        guard let path else {
            playerView.player = nil
            setPlaying(false)
            setFileRow(false)
            hintTitle.stringValue = "把本地成片拖到这里"
            hintSubtitle.stringValue = "可选：关联后在这里播放，边看边写"
            return
        }
        setFileRow(true)
        let url = URL(fileURLWithPath: path)
        fileLabel.stringValue = "成片：" + url.lastPathComponent
        fileLabel.toolTip = path
        guard onDisk else {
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

    private func updateSurface(animated: Bool = false) {
        let active = dragging
        surface.dynamicBackgroundProvider = { active ? NSColor.controlAccentColor.withAlphaComponent(0.10) : NSColor.labelColor.withAlphaComponent(0.025) }
        surface.dynamicBorderProvider = { active ? NSColor.controlAccentColor : ThemeTokens.hairlineBorder }
        if animated, window != nil { surface.animateAppearanceChange(duration: Motion.quick) }
    }

    func chooseVideo() { chooseTapped() }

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
