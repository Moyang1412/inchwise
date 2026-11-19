import AVFoundation
import AVKit
import AppKit

// MARK: - 3. Media Review Workspace (审片: 16:9 AVPlayerView + @mm:ss + QA)

final class MediaReviewWorkspaceView: NSView, NSTextFieldDelegate {
    static let supportedMediaExtensions = ["mp4", "mov", "m4v", "mp3", "wav", "m4a"]
    static let unsupportedVideoExtensions = ["mkv", "webm", "avi", "flv", "wmv"]
    private static let codePreviewExtensions: Set<String> = [
        "c", "cc", "cpp", "cs", "css", "go", "h", "hpp", "html", "java", "js", "json", "jsx",
        "kt", "m", "mm", "php", "py", "rb", "rs", "sh", "sql", "swift", "toml", "ts", "tsx", "xml", "yaml", "yml", "zsh",
    ]

    let store: WorkspaceStore
    var onRequestScanDirectory: (() -> Void)?
    var onPickOrCreateItem: (() -> Void)?
    var onMutated: (() -> Void)?

    let assetScroll: NSScrollView
    let assetStack: NSStackView
    let previewHost = NSView()
    let playerStageView = ThemedLayerView()
    let playerView = AVPlayerView()
    let imagePreview = NSImageView()
    let textScroll: NSScrollView
    let textPreview: NSTextView
    var emptyPreviewView: NSView!
    let playerErrorOverlay = NSView()
    let errorTitleLabel = NSTextField(labelWithString: "")
    let errorDetailLabel = PanelUI.makeCaption("", size: 12)
    lazy var errorActionBtn = PanelUI.makeActionButton("重新关联媒体文件…", target: self, action: #selector(importAssetTapped))

    let tcField = SoftTextField()
    let noteCategory = SoftPopupButton()
    let noteField = SoftTextField()
    lazy var noteDrafts = EditDrafts(store: store)
    var restoredNotes: [String: String] = [:]
    let notesScroll: NSScrollView
    let notesStack: NSStackView
    private var noteNavigationButtons: [NSButton] = []
    let qaTextView: NSTextView
    let qaScroll: NSScrollView
    var qaReportText = "" {
        didSet {
            if qaReportText != oldValue { renderQAReport() }
        }
    }
    lazy var qaEmptyOverlay = PanelUI.makeEmptyState(
        symbol: "checkmark.shield", brand: .review,
        title: "尚未运行本次自检",
        subtitle: "运行发布前自检，核对 5 秒钩子、禁用套话、封面安全区与未闭环批注。"
    )

    var assets: [ResolvedAssetItem] = []
    var selectedAssetPath: String?
    private var previewRequest = UUID()
    private var previewReadingTimer: Timer?
    var probedAssetPath: String?
    var latestProbeReport: MediaProbeReport?
    var lastLoadedItemID: String?
    var itemControls: [NSControl] = []
    var statusObservation: NSKeyValueObservation?
    private lazy var passReviewButton = PanelUI.makeActionButton("审片通过", target: self, action: #selector(passReviewTapped), prominent: true)
    private lazy var linkVideoButton = PanelUI.makeActionButton("关联成片…", target: self, action: #selector(importVideoTapped), prominent: true)
    lazy var dropStage = ReviewDropStage(target: self, linkVideo: #selector(importVideoTapped), linkOther: #selector(importAssetTapped))
    let timelineStrip = ReviewTimelineStrip()
    lazy var timelineStripHeight = timelineStrip.heightAnchor.constraint(equalToConstant: 0)
    var timeObserver: Any?
    weak var timeObserverPlayer: AVPlayer?

    var hasActivePlayer: Bool { playerView.player != nil }
    var isItemActionEnabled: Bool { itemControls.allSatisfy(\.isEnabled) }
    var isPlayerErrorVisible: Bool { !playerErrorOverlay.isHidden }
    var playerErrorTitleText: String { errorTitleLabel.stringValue }

    func stopAndClearPlayer() {
        removeTimeObserver()
        statusObservation?.invalidate()
        statusObservation = nil
        playerView.player?.pause()
        playerView.player?.replaceCurrentItem(with: nil)
        playerView.player = nil
    }

    func stopPlayback() {
        stopAndClearPlayer()
    }

    init(store: WorkspaceStore) {
        self.store = store
        (assetScroll, assetStack) = PanelUI.makeScrollStack(spacing: 6)
        (textScroll, textPreview) = PanelUI.makeTextView(editable: false, font: ThemeTokens.Typography.body)
        (notesScroll, notesStack) = PanelUI.makeScrollStack(spacing: 6)
        (qaScroll, qaTextView) = PanelUI.makeTextView(
            editable: false, font: ThemeTokens.Typography.body, inset: NSSize(width: 0, height: 2))
        qaScroll.drawsBackground = false
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        let importAssetBtn = PanelUI.makeActionButton("关联素材…", target: self, action: #selector(importAssetTapped))
        let rejectBtn = PanelUI.makeInlineButton("退回修改", target: self, action: #selector(requestChangesTapped))
        let menuItems = [
            NSMenuItem(title: "运行自检", action: #selector(runQATapped), keyEquivalent: ""),
            NSMenuItem(title: "音频体检", action: #selector(auditAudioTapped), keyEquivalent: ""),
            NSMenuItem(title: "扫描目录…", action: #selector(scanDirTapped), keyEquivalent: ""),
        ]
        menuItems.forEach { $0.target = self }
        let more = PanelUI.makeMoreMenuButton(menuItems, toolTip: "更多审片操作")
        let pass = passReviewButton
        let linkVideo = linkVideoButton
        [importAssetBtn, rejectBtn, pass, linkVideo, more].forEach { $0.controlSize = .small }

        let topBar = NSStackView(views: [importAssetBtn, NSView(), rejectBtn, linkVideo, pass, more])
        topBar.orientation = .horizontal
        topBar.alignment = .centerY
        topBar.spacing = ThemeTokens.Spacing.sm
        topBar.detachesHiddenViews = true
        topBar.translatesAutoresizingMaskIntoConstraints = false
        let topBarHeight = topBar.heightAnchor.constraint(equalToConstant: 28)

        let assetCard = NSView()
        let assetTitle = PanelUI.makeInlineCaption("关联素材文件", size: 12)
        assetTitle.translatesAutoresizingMaskIntoConstraints = false
        assetScroll.translatesAutoresizingMaskIntoConstraints = false
        assetCard.addSubview(assetTitle)
        assetCard.addSubview(assetScroll)
        NSLayoutConstraint.activate([
            assetCard.widthAnchor.constraint(equalToConstant: 220),
            assetTitle.topAnchor.constraint(equalTo: assetCard.topAnchor),
            assetTitle.leadingAnchor.constraint(equalTo: assetCard.leadingAnchor, constant: 12),
            assetTitle.trailingAnchor.constraint(equalTo: assetCard.trailingAnchor, constant: -12),
            assetScroll.topAnchor.constraint(equalTo: assetTitle.bottomAnchor, constant: 8),
            assetScroll.leadingAnchor.constraint(equalTo: assetCard.leadingAnchor, constant: 10),
            assetScroll.trailingAnchor.constraint(equalTo: assetCard.trailingAnchor, constant: -10),
            assetScroll.bottomAnchor.constraint(equalTo: assetCard.bottomAnchor, constant: -10),
        ])

        let playerCard = buildPlayerCard()

        let middle = NSView()
        middle.translatesAutoresizingMaskIntoConstraints = false
        assetCard.translatesAutoresizingMaskIntoConstraints = false
        playerCard.translatesAutoresizingMaskIntoConstraints = false
        middle.addSubview(assetCard)
        middle.addSubview(playerCard)
        let leadingWithAssets = playerCard.leadingAnchor.constraint(equalTo: assetCard.trailingAnchor, constant: 12)
        let leadingWithoutAssets = playerCard.leadingAnchor.constraint(equalTo: middle.leadingAnchor)
        let (bottom, bottomControls) = buildBottomArea()
        let bottomWithMedia = bottom.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 12)
        let bottomWithoutMedia = middle.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        updateMediaVisibility = { hasSelection, hasAssets, hasVideo in
            // No files yet: the drop stage carries both link actions, so the bar stays out of the way.
            topBarHeight.constant = hasAssets ? 28 : 0
            importAssetBtn.isHidden = !hasAssets
            rejectBtn.isHidden = !hasAssets
            linkVideo.isHidden = !hasAssets || hasVideo
            pass.isHidden = !hasVideo
            more.isHidden = !hasAssets
            more.isEnabled = hasAssets
            let showAssetPanel = hasAssets || !hasSelection
            assetCard.isHidden = !showAssetPanel
            bottom.isHidden = !hasAssets
            if showAssetPanel { leadingWithoutAssets.isActive = false; leadingWithAssets.isActive = true }
            else { leadingWithAssets.isActive = false; leadingWithoutAssets.isActive = true }
            if hasAssets { bottomWithoutMedia.isActive = false; bottomWithMedia.isActive = true }
            else { bottomWithMedia.isActive = false; bottomWithoutMedia.isActive = true }
        }
        NSLayoutConstraint.activate([
            assetCard.topAnchor.constraint(equalTo: middle.topAnchor),
            assetCard.leadingAnchor.constraint(equalTo: middle.leadingAnchor),
            assetCard.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
            playerCard.topAnchor.constraint(equalTo: middle.topAnchor),
            playerCard.trailingAnchor.constraint(equalTo: middle.trailingAnchor),
            playerCard.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
        ])

        addSubview(topBar)
        addSubview(middle)
        addSubview(bottom)
        updateMediaVisibility?(false, false, false)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            topBarHeight,

            middle.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: ThemeTokens.Spacing.lg),
            middle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            middle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            bottom.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            bottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        itemControls = [importAssetBtn, linkVideo, pass, rejectBtn] + bottomControls
    }

    private func buildPlayerCard() -> NSView {
        let playerCard = NSView()
        playerStageView.dynamicBackgroundProvider = { NSColor.black.withAlphaComponent(0.92) }
        playerStageView.cornerRadiusValue = ThemeTokens.Radius.md
        playerStageView.clipsToBounds = true
        playerStageView.translatesAutoresizingMaskIntoConstraints = false

        playerView.controlsStyle = .inline
        PanelUI.pinFill(playerView, inside: playerStageView)

        imagePreview.imageScaling = .scaleProportionallyUpOrDown
        emptyPreviewView = makeEmptyPreview()

        setupPlayerErrorOverlay()
        [imagePreview, textScroll, emptyPreviewView].forEach {
            PanelUI.pinFill($0!, inside: previewHost)
            $0!.isHidden = true
        }
        previewHost.addSubview(playerStageView)
        let fitWidth = playerStageView.widthAnchor.constraint(equalTo: previewHost.widthAnchor)
        fitWidth.priority = .defaultLow
        let fitHeight = playerStageView.heightAnchor.constraint(equalTo: previewHost.heightAnchor)
        fitHeight.priority = .defaultLow
        NSLayoutConstraint.activate([
            playerStageView.centerXAnchor.constraint(equalTo: previewHost.centerXAnchor),
            playerStageView.topAnchor.constraint(equalTo: previewHost.topAnchor),
            playerStageView.widthAnchor.constraint(equalTo: playerStageView.heightAnchor, multiplier: 16.0 / 9.0),
            playerStageView.widthAnchor.constraint(lessThanOrEqualTo: previewHost.widthAnchor),
            playerStageView.heightAnchor.constraint(lessThanOrEqualTo: previewHost.heightAnchor),
            fitWidth,
            fitHeight,
        ])
        playerStageView.isHidden = true

        previewHost.addSubview(playerErrorOverlay)
        playerErrorOverlay.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            playerErrorOverlay.centerXAnchor.constraint(equalTo: previewHost.centerXAnchor),
            playerErrorOverlay.centerYAnchor.constraint(equalTo: previewHost.centerYAnchor),
            playerErrorOverlay.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            playerErrorOverlay.widthAnchor.constraint(lessThanOrEqualTo: previewHost.widthAnchor, constant: -32),
        ])
        playerErrorOverlay.isHidden = true
        emptyPreviewView.isHidden = false
        timelineStrip.onSeek = { [weak self] seconds in self?.seekTimeline(to: seconds) }
        timelineStrip.isHidden = true
        previewHost.translatesAutoresizingMaskIntoConstraints = false
        timelineStrip.translatesAutoresizingMaskIntoConstraints = false
        playerCard.addSubview(previewHost)
        playerCard.addSubview(timelineStrip)
        NSLayoutConstraint.activate([
            previewHost.topAnchor.constraint(equalTo: playerCard.topAnchor),
            previewHost.leadingAnchor.constraint(equalTo: playerCard.leadingAnchor, constant: 10),
            previewHost.trailingAnchor.constraint(equalTo: playerCard.trailingAnchor, constant: -10),
            timelineStrip.topAnchor.constraint(equalTo: previewHost.bottomAnchor, constant: 4),
            timelineStrip.leadingAnchor.constraint(equalTo: playerStageView.leadingAnchor),
            timelineStrip.trailingAnchor.constraint(equalTo: playerStageView.trailingAnchor),
            timelineStrip.bottomAnchor.constraint(equalTo: playerCard.bottomAnchor, constant: -10),
            timelineStripHeight,
        ])
        return playerCard
    }

    private func setupPlayerErrorOverlay() {
        let icon = NSImageView()
        if let sym = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) {
            icon.image = sym
        }
        icon.contentTintColor = .systemOrange
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        errorTitleLabel.font = ThemeTokens.Typography.sectionTitle
        errorTitleLabel.alignment = .center
        errorDetailLabel.alignment = .center
        errorDetailLabel.maximumNumberOfLines = 4
        let stack = NSStackView(views: [icon, errorTitleLabel, errorDetailLabel, errorActionBtn])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        PanelUI.pin(stack, inside: playerErrorOverlay, insets: NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20))
    }

    private func buildBottomArea() -> (NSView, [NSControl]) {
        let notesCard = NSView()
        let notesTitle = PanelUI.makeSectionTitle("时间码审片批注")
        notesTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        let grabTcBtn = PanelUI.makeActionButton("@ 当前点", target: self, action: #selector(grabTimecodeTapped))
        let frameCoverBtn = PanelUI.makeActionButton("截帧封面", target: self, action: #selector(captureFrameCoverTapped(_:)))
        [grabTcBtn, frameCoverBtn].forEach { $0.controlSize = .small }
        let notesHeader = NSStackView(views: [notesTitle, NSView(), grabTcBtn, frameCoverBtn])
        notesHeader.orientation = .horizontal
        notesHeader.alignment = .centerY
        notesHeader.spacing = 6
        notesHeader.translatesAutoresizingMaskIntoConstraints = false
        tcField.placeholderString = "00:05"
        tcField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        noteCategory.addItems(withTitles: ["画面", "节奏", "字幕", "音频", "钩子"])
        noteField.placeholderString = "写下具体修改意见…"
        noteField.delegate = self
        let addNoteBtn = PanelUI.makeActionButton("添加批注", target: self, action: #selector(addNoteTapped))
        noteField.target = self
        noteField.action = #selector(addNoteTapped)
        let composer = NSStackView(views: [tcField, noteCategory, noteField, addNoteBtn])
        composer.orientation = .horizontal
        composer.alignment = .centerY
        composer.spacing = 6
        composer.translatesAutoresizingMaskIntoConstraints = false
        notesScroll.translatesAutoresizingMaskIntoConstraints = false
        notesCard.addSubview(notesHeader)
        notesCard.addSubview(composer)
        notesCard.addSubview(notesScroll)
        NSLayoutConstraint.activate([
            notesHeader.topAnchor.constraint(equalTo: notesCard.topAnchor, constant: 12),
            notesHeader.leadingAnchor.constraint(equalTo: notesCard.leadingAnchor, constant: 12),
            notesHeader.trailingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: -12),
            composer.topAnchor.constraint(equalTo: notesHeader.bottomAnchor, constant: 8),
            composer.leadingAnchor.constraint(equalTo: notesCard.leadingAnchor, constant: 12),
            composer.trailingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: -12),
            notesScroll.topAnchor.constraint(equalTo: composer.bottomAnchor, constant: 8),
            notesScroll.leadingAnchor.constraint(equalTo: notesCard.leadingAnchor, constant: 12),
            notesScroll.trailingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: -12),
            notesScroll.bottomAnchor.constraint(equalTo: notesCard.bottomAnchor, constant: -12),
        ])

        let qaCard = NSView()
        let qaTitle = PanelUI.makeInlineCaption("自动检查与门禁报告", size: 12)
        qaTitle.translatesAutoresizingMaskIntoConstraints = false
        let qaHost = NSView()
        qaHost.translatesAutoresizingMaskIntoConstraints = false
        qaEmptyOverlay.translatesAutoresizingMaskIntoConstraints = false
        PanelUI.pinFill(qaScroll, inside: qaHost)
        qaHost.addSubview(qaEmptyOverlay)
        NSLayoutConstraint.activate([
            qaEmptyOverlay.centerXAnchor.constraint(equalTo: qaHost.centerXAnchor),
            qaEmptyOverlay.centerYAnchor.constraint(equalTo: qaHost.centerYAnchor),
            qaEmptyOverlay.widthAnchor.constraint(lessThanOrEqualTo: qaHost.widthAnchor, constant: -16),
        ])
        qaCard.addSubview(qaTitle)
        qaCard.addSubview(qaHost)
        NSLayoutConstraint.activate([
            qaTitle.topAnchor.constraint(equalTo: qaCard.topAnchor, constant: 12),
            qaTitle.leadingAnchor.constraint(equalTo: qaCard.leadingAnchor, constant: 12),
            qaTitle.trailingAnchor.constraint(equalTo: qaCard.trailingAnchor, constant: -12),
            qaHost.topAnchor.constraint(equalTo: qaTitle.bottomAnchor, constant: 8),
            qaHost.leadingAnchor.constraint(equalTo: qaCard.leadingAnchor, constant: 12),
            qaHost.trailingAnchor.constraint(equalTo: qaCard.trailingAnchor, constant: -12),
            qaHost.bottomAnchor.constraint(equalTo: qaCard.bottomAnchor, constant: -12),
        ])

        let bottom = NSView()
        bottom.translatesAutoresizingMaskIntoConstraints = false
        notesCard.translatesAutoresizingMaskIntoConstraints = false
        qaCard.translatesAutoresizingMaskIntoConstraints = false
        bottom.addSubview(notesCard)
        bottom.addSubview(qaCard)
        NSLayoutConstraint.activate([
            bottom.heightAnchor.constraint(equalToConstant: 230),
            notesCard.topAnchor.constraint(equalTo: bottom.topAnchor),
            notesCard.leadingAnchor.constraint(equalTo: bottom.leadingAnchor),
            notesCard.bottomAnchor.constraint(equalTo: bottom.bottomAnchor),
            qaCard.topAnchor.constraint(equalTo: bottom.topAnchor),
            qaCard.leadingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: 12),
            qaCard.trailingAnchor.constraint(equalTo: bottom.trailingAnchor),
            qaCard.bottomAnchor.constraint(equalTo: bottom.bottomAnchor),
            notesCard.widthAnchor.constraint(equalTo: qaCard.widthAnchor, multiplier: 1.25),
        ])
        return (bottom, [grabTcBtn, frameCoverBtn, tcField, noteCategory, noteField, addNoteBtn])
    }

    private var updateMediaVisibility: ((_ hasSelection: Bool, _ hasAssets: Bool, _ hasVideo: Bool) -> Void)?

    func reload() {
        guard let item = store.selectedItem else {
            updateMediaVisibility?(false, false, false)
            lastLoadedItemID = nil
            assets = []
            selectedAssetPath = nil
            probedAssetPath = nil
            latestProbeReport = nil
            stopAndClearPlayer()
            noteNavigationButtons.removeAll(keepingCapacity: true)
            assetStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "tray", brand: .review, title: "未选中内容条目", subtitle: "请先从左侧列表选择一条内容后再关联成片与时间码批注。", actionTitle: "选择或新建条目", target: self, action: #selector(pickOrCreateItemTapped)), to: assetStack)
            notesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "text.bubble", title: "暂无时间码批注", subtitle: "选中内容后可添加或跳转时间码批注。"), to: notesStack)
            qaReportText = ""
            imagePreview.image = nil
            textPreview.string = ""
            showPreview(path: nil)
            PanelUI.setItemControls(itemControls, hasSelection: false)
            refreshTimelineStrip()
            return
        }
        PanelUI.setItemControls(itemControls, hasSelection: true)
        if lastLoadedItemID != item.id {
            lastLoadedItemID = item.id
            selectedAssetPath = nil
            probedAssetPath = nil
            latestProbeReport = nil
            stopAndClearPlayer()
            tcField.stringValue = ""
            noteField.stringValue = restoredNotes[item.id] ?? ""
            qaReportText = ""
        }

        assets = store.resolvedAssets(for: item.id)
        let hasVideo = assets.contains { !$0.resolvedPath.isEmpty && ["mp4", "mov", "m4v"].contains(URL(fileURLWithPath: $0.resolvedPath).pathExtension.lowercased()) }
        updateMediaVisibility?(true, !assets.isEmpty, hasVideo)
        if selectedAssetPath == nil || !assets.contains(where: { $0.resolvedPath == selectedAssetPath }) {
            selectedAssetPath = assets.first(where: { !$0.resolvedPath.isEmpty })?.resolvedPath
        }
        assetStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if assets.isEmpty {
            showPreview(path: nil)
        } else {
            for (idx, asset) in assets.enumerated() {
                let rowCard = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
                rowCard.isSelectedCard = (!asset.resolvedPath.isEmpty && asset.resolvedPath == selectedAssetPath)
                let btn = PanelUI.makeInlineButton("\(asset.displayName) · \(asset.role)", target: self, action: #selector(selectAssetTapped(_:)))
                btn.alignment = .left
                btn.lineBreakMode = .byTruncatingMiddle
                btn.setContentCompressionResistancePriority(.init(249), for: .horizontal)
                btn.toolTip = "\(asset.displayName) · \(asset.role)\n\(asset.resolvedPath)"
                btn.tag = idx
                PanelUI.pin(btn, inside: rowCard, insets: NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4))
                PanelUI.addFullWidthRow(rowCard, to: assetStack)
            }
            showPreview(path: selectedAssetPath)
        }

        notesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        noteNavigationButtons.removeAll(keepingCapacity: true)
        if item.reviewNotes.isEmpty {
            notesStack.addArrangedSubview(PanelUI.makeCaption("暂无时间码批注", size: 12))
            let firstNote = PanelUI.makeInlineButton("在当前时间码记一条", target: self, action: #selector(focusNoteComposerTapped))
            firstNote.toolTip = "输入 mm:ss 或在播放成片时点击「@ 当前点」。"
            notesStack.addArrangedSubview(firstNote)
        } else {
            for (idx, n) in item.reviewNotes.enumerated() {
                let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
                let seekBtn = PanelUI.makeInlineButton(n.formattedTimecode, target: self, action: #selector(seekToNoteTapped(_:)))
                seekBtn.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
                seekBtn.imagePosition = .imageLeading
                seekBtn.font = ThemeTokens.Typography.mono
                seekBtn.toolTip = "点击跳转到 \(n.formattedTimecode) 播放"
                seekBtn.tag = idx
                noteNavigationButtons.append(seekBtn)
                let category = PanelUI.makeInlineCaption(n.category, size: 11)
                let text = PanelUI.makeInlineCaption(n.note, size: 12, horizontalCompression: .init(248))
                text.toolTip = n.note
                text.textColor = n.resolved ? .secondaryLabelColor : .labelColor
                let status = StatusDotLabel(text: n.resolved ? "已解决" : "待修改", tint: n.resolved ? .systemGreen : .systemOrange)
                let toggleBtn = PanelUI.makeInlineButton(n.resolved ? "重新打开" : "标为已解决", target: self, action: #selector(toggleNoteTapped(_:)))
                toggleBtn.tag = idx
                let row = NSStackView(views: [seekBtn, category, text, NSView(), status, toggleBtn])
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 6
                PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4))
                card.revealOnHover([toggleBtn])
                PanelUI.addFullWidthRow(card, to: notesStack)
            }
        }
        refreshTimelineStrip()
    }

    func focusPipelineReview(openNote: Bool) {
        if openNote, let idx = store.selectedItem?.reviewNotes.firstIndex(where: { !$0.resolved }),
           noteNavigationButtons.indices.contains(idx) {
            let button = noteNavigationButtons[idx]
            layoutSubtreeIfNeeded()
            button.scrollToVisible(button.bounds)
            window?.makeFirstResponder(button)
            seekToNoteTapped(button)
        } else if !playerStageView.isHidden {
            window?.makeFirstResponder(playerView)
        } else {
            window?.makeFirstResponder(!linkVideoButton.isHidden ? linkVideoButton : passReviewButton.isHidden ? dropStage.linkButton : passReviewButton)
        }
    }

    func showPreview(path: String?) {
        let token = UUID()
        previewRequest = token
        previewReadingTimer?.invalidate()
        playerStageView.isHidden = true
        imagePreview.isHidden = true
        textScroll.isHidden = true
        emptyPreviewView.isHidden = true
        playerErrorOverlay.isHidden = true

        guard let path, !path.isEmpty else {
            stopAndClearPlayer()
            emptyPreviewView.isHidden = false
            return
        }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            stopAndClearPlayer()
            showPlayerError(
                title: "媒体文件已移动或丢失",
                detail: "未在路径找到「\(url.lastPathComponent)」，请重新关联本地文件或重新扫描项目目录。",
                buttonTitle: "重新关联媒体文件…"
            )
            return
        }
        let ext = url.pathExtension.lowercased()
        if Self.unsupportedVideoExtensions.contains(ext) {
            stopAndClearPlayer()
            showPlayerError(
                title: "暂不支持播放 .\(ext.uppercased()) 格式",
                detail: "原生播放器当前仅支持 MP4 / MOV / M4V / MP3 / WAV / M4A，请转码为 MP4 后再关联。",
                buttonTitle: "选择支持格式的文件…"
            )
            return
        }
        if Self.supportedMediaExtensions.contains(ext) {
            playerStageView.isHidden = false
            if (playerView.player?.currentItem?.asset as? AVURLAsset)?.url != url {
                stopAndClearPlayer()
                let avItem = AVPlayerItem(url: url)
                statusObservation = avItem.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                    guard item.status == .failed else { return }
                    let errDesc = item.error?.localizedDescription ?? "媒体流无法解码"
                    Task { @MainActor [weak self] in
                        guard let self, self.selectedAssetPath == path else { return }
                        self.stopAndClearPlayer()
                        self.playerStageView.isHidden = true
                        self.showPlayerError(
                            title: "媒体无法播放",
                            detail: "加载「\(url.lastPathComponent)」失败：\(errDesc)。",
                            buttonTitle: "重新关联媒体文件…"
                        )
                    }
                }
                playerView.player = AVPlayer(playerItem: avItem)
            }
            if probedAssetPath != path {
                probedAssetPath = path
                latestProbeReport = nil
                MediaToolchainService.shared.probeMedia(at: url) { [weak self] report in
                    guard let self, self.selectedAssetPath == path, let report else { return }
                    self.latestProbeReport = report
                    self.appendProbeReportToQA(report)
                }
            } else if let report = latestProbeReport {
                appendProbeReportToQA(report)
            }
        } else {
            stopAndClearPlayer()
            let isImage = ["png", "jpg", "jpeg", "webp", "heic", "gif"].contains(ext)
            previewReadingTimer = LocalFileRead.perform({
                (isImage ? LocalFileRead.image(url) : nil, isImage ? nil : LocalFileRead.textPreview(url))
            }, loading: { [weak self] in
                guard let self, self.previewRequest == token else { return }
                self.textPreview.string = "正在读取…"
                self.textPreview.font = ThemeTokens.Typography.body
                self.textScroll.isHidden = false
            }, completion: { [weak self] image, text in
                guard let self, self.previewRequest == token, self.selectedAssetPath == path else { return }
                self.textScroll.isHidden = true
                if let image {
                    self.imagePreview.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                    self.imagePreview.isHidden = false
                } else if let text {
                    self.textPreview.string = text
                    self.textPreview.font = Self.codePreviewExtensions.contains(ext) ? ThemeTokens.Typography.code : ThemeTokens.Typography.body
                    self.textScroll.isHidden = false
                } else {
                    self.showPlayerError(title: "暂不支持预览该文件", detail: "「\(url.lastPathComponent)」不是可播放的音视频或图片文件。", buttonTitle: "重新关联媒体文件…")
                }
            })
        }
    }

    private func showPlayerError(title: String, detail: String, buttonTitle: String = "重新关联媒体文件…") {
        errorTitleLabel.stringValue = title
        errorDetailLabel.stringValue = detail
        errorActionBtn.title = buttonTitle
        PanelUI.setItemControls([errorActionBtn], hasSelection: store.selectedItem != nil)
        playerErrorOverlay.isHidden = false
    }

    @objc private func pickOrCreateItemTapped() {
        onPickOrCreateItem?()
    }
}
