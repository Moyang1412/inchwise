import AVFoundation
import AVKit
import AppKit

// MARK: - 3. Media Review Workspace (审片: 16:9 AVPlayerView + @mm:ss + QA)

final class MediaReviewWorkspaceView: NSView, NSTextFieldDelegate {
    static let supportedMediaExtensions = ["mp4", "mov", "m4v", "mp3", "wav", "m4a"]
    static let unsupportedVideoExtensions = ["mkv", "webm", "avi", "flv", "wmv"]

    let store: WorkspaceStore
    var onRequestScanDirectory: (() -> Void)?
    var onPickOrCreateItem: (() -> Void)?
    var onMutated: (() -> Void)?

    let qaBadge = PillBadgeView(text: "待自检", tint: .secondaryLabelColor)
    let reviewBadge = PillBadgeView(text: "待审片", tint: .secondaryLabelColor)
    let notesBadge = PillBadgeView(text: "0 待改批注", tint: .secondaryLabelColor)

    let assetScroll: NSScrollView
    let assetStack: NSStackView
    let previewHost = NSView()
    let playerStageView = ThemedLayerView()
    let playerView = AVPlayerView()
    let imagePreview = NSImageView()
    let textScroll: NSScrollView
    let textPreview: NSTextView
    var emptyPreviewView: NSView!
    let playerErrorOverlay = PanelUI.makeCard(radius: ThemeTokens.Radius.md, borderAlpha: 0.45)
    let errorTitleLabel = NSTextField(labelWithString: "")
    let errorDetailLabel = PanelUI.makeCaption("", size: 12)
    lazy var errorActionBtn = PanelUI.makeActionButton("重新关联媒体文件…", target: self, action: #selector(importAssetTapped), prominent: true)

    let tcField = SoftTextField()
    let noteCategory = SoftPopupButton()
    let noteField = SoftTextField()
    lazy var noteDrafts = EditDrafts(store: store)
    var restoredNotes: [String: String] = [:]
    let notesScroll: NSScrollView
    let notesStack: NSStackView
    let qaTextView: NSTextView
    let qaScroll: NSScrollView
    lazy var qaEmptyOverlay = PanelUI.makeEmptyState(
        symbol: "checkmark.shield",
        title: "尚未运行本次自检",
        subtitle: "运行发布前自检，核对 5 秒钩子、禁用套话、封面安全区与未闭环批注。",
        actionTitle: "立即运行自检",
        target: self,
        action: #selector(runQATapped)
    )

    var assets: [ResolvedAssetItem] = []
    var selectedAssetPath: String?
    var probedAssetPath: String?
    var latestProbeReport: MediaProbeReport?
    var lastLoadedItemID: String?
    var itemControls: [NSControl] = []
    var statusObservation: NSKeyValueObservation?
    private var mediaDependentControls: [NSView] = []

    var hasActivePlayer: Bool { playerView.player != nil }
    var isItemActionEnabled: Bool { itemControls.allSatisfy(\.isEnabled) }
    var isPlayerErrorVisible: Bool { !playerErrorOverlay.isHidden }
    var playerErrorTitleText: String { errorTitleLabel.stringValue }

    func stopAndClearPlayer() {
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
        (textScroll, textPreview) = PanelUI.makeTextView(editable: false, font: .monospacedSystemFont(ofSize: 12, weight: .regular))
        (notesScroll, notesStack) = PanelUI.makeScrollStack(spacing: 6)
        (qaScroll, qaTextView) = PanelUI.makeTextView(editable: false, font: .monospacedSystemFont(ofSize: 11.5, weight: .regular))
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        let importAssetBtn = PanelUI.makeActionButton("关联素材…", target: self, action: #selector(importAssetTapped))
        let scanDirBtn = PanelUI.makeActionButton("扫描目录…", target: self, action: #selector(scanDirTapped))
        let audioBtn = PanelUI.makeActionButton("音频体检", target: self, action: #selector(auditAudioTapped))
        let qaBtn = PanelUI.makeActionButton("运行自检", target: self, action: #selector(runQATapped))
        let passBtn = PanelUI.makeActionButton("审片通过", target: self, action: #selector(passReviewTapped), prominent: true)
        let rejectBtn = PanelUI.makeActionButton("退回修改", target: self, action: #selector(requestChangesTapped))
        [importAssetBtn, scanDirBtn, audioBtn, qaBtn, passBtn, rejectBtn].forEach { $0.controlSize = .small }

        let topRow1 = NSStackView(views: [qaBadge, reviewBadge, notesBadge, NSView(), qaBtn, passBtn, rejectBtn])
        topRow1.orientation = .horizontal
        topRow1.alignment = .centerY
        topRow1.spacing = 6
        let assetCap = PanelUI.makeInlineCaption("素材与音频检测:", size: 11)
        let topRow2 = NSStackView(views: [assetCap, importAssetBtn, scanDirBtn, audioBtn, NSView()])
        topRow2.orientation = .horizontal
        topRow2.alignment = .centerY
        topRow2.spacing = 6

        let topBar = NSStackView(views: [topRow1, topRow2])
        topBar.orientation = .vertical
        topBar.alignment = .leading
        topBar.spacing = 6
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topRow1.widthAnchor.constraint(equalTo: topBar.widthAnchor).isActive = true
        topRow2.widthAnchor.constraint(equalTo: topBar.widthAnchor).isActive = true

        let assetCard = PanelUI.makeCard()
        let assetTitle = PanelUI.makeSectionTitle("关联素材文件")
        assetTitle.translatesAutoresizingMaskIntoConstraints = false
        assetScroll.translatesAutoresizingMaskIntoConstraints = false
        assetCard.addSubview(assetTitle)
        assetCard.addSubview(assetScroll)
        NSLayoutConstraint.activate([
            assetCard.widthAnchor.constraint(equalToConstant: 220),
            assetTitle.topAnchor.constraint(equalTo: assetCard.topAnchor, constant: 12),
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
        NSLayoutConstraint.activate([
            assetCard.topAnchor.constraint(equalTo: middle.topAnchor),
            assetCard.leadingAnchor.constraint(equalTo: middle.leadingAnchor),
            assetCard.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
            playerCard.topAnchor.constraint(equalTo: middle.topAnchor),
            playerCard.leadingAnchor.constraint(equalTo: assetCard.trailingAnchor, constant: 12),
            playerCard.trailingAnchor.constraint(equalTo: middle.trailingAnchor),
            playerCard.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
        ])

        let (bottom, bottomControls) = buildBottomArea()

        addSubview(topBar)
        addSubview(middle)
        addSubview(bottom)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            topBar.heightAnchor.constraint(equalToConstant: 58),

            middle.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            middle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            middle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            bottom.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 12),
            bottom.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            bottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        itemControls = [importAssetBtn, scanDirBtn, audioBtn, qaBtn, passBtn, rejectBtn] + bottomControls
        mediaDependentControls = [assetCap, importAssetBtn, audioBtn] + Array(bottomControls.prefix(2))
    }

    private func buildPlayerCard() -> NSView {
        let playerCard = PanelUI.makeCard()
        playerStageView.dynamicBackgroundProvider = { NSColor.black.withAlphaComponent(0.92) }
        playerStageView.cornerRadiusValue = ThemeTokens.Radius.md
        playerStageView.clipsToBounds = true
        playerStageView.translatesAutoresizingMaskIntoConstraints = false

        playerView.controlsStyle = .inline
        PanelUI.pinFill(playerView, inside: playerStageView)

        imagePreview.imageScaling = .scaleProportionallyUpOrDown
        emptyPreviewView = PanelUI.makeEmptyState(
            symbol: "film.stack",
            title: "尚未关联可播放的音视频成片",
            subtitle: "从素材列表关联本地音视频后，可在此播放并记录时间码批注。"
        )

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
            playerStageView.centerYAnchor.constraint(equalTo: previewHost.centerYAnchor),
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
        PanelUI.pin(previewHost, inside: playerCard, insets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
        return playerCard
    }

    private func setupPlayerErrorOverlay() {
        let icon = NSImageView()
        if let sym = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) {
            icon.image = sym
        }
        icon.contentTintColor = .systemOrange
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        errorTitleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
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
        let notesCard = PanelUI.makeCard()
        let notesTitle = PanelUI.makeSectionTitle("时间码审片批注")
        notesTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        let grabTcBtn = PanelUI.makeActionButton("@ 当前点", target: self, action: #selector(grabTimecodeTapped))
        let frameCoverBtn = PanelUI.makeActionButton("截帧封面", target: self, action: #selector(captureFrameCoverTapped))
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
        let addNoteBtn = PanelUI.makeActionButton("添加批注", target: self, action: #selector(addNoteTapped), prominent: true)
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

        let qaCard = PanelUI.makeCard()
        let qaTitle = PanelUI.makeSectionTitle("自动检查与门禁报告")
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

    func reload() {
        guard let item = store.selectedItem else {
            mediaDependentControls.forEach { $0.isHidden = true }
            lastLoadedItemID = nil
            assets = []
            selectedAssetPath = nil
            probedAssetPath = nil
            latestProbeReport = nil
            stopAndClearPlayer()
            qaBadge.update(text: "待自检", tint: .secondaryLabelColor)
            reviewBadge.update(text: "待审片", tint: .secondaryLabelColor)
            notesBadge.update(text: "0 待改批注", tint: .secondaryLabelColor)
            assetStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "tray", title: "未选中内容条目", subtitle: "请先从左侧列表选择一条内容后再关联成片与时间码批注。", actionTitle: "选择或新建条目", target: self, action: #selector(pickOrCreateItemTapped)), to: assetStack)
            notesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "text.bubble", title: "暂无时间码批注", subtitle: "选中内容后可添加或跳转时间码批注。"), to: notesStack)
            qaTextView.string = ""
            updateQAEmptyOverlay()
            imagePreview.image = nil
            textPreview.string = ""
            showPreview(path: nil)
            PanelUI.setItemControls(itemControls, hasSelection: false)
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
            qaTextView.string = ""
        }
        updateQAEmptyOverlay()

        let wf = store.contentWorkflow(for: item.id)
        let openNotes = item.reviewNotes.filter { !$0.resolved }.count
        let qaInfo = qaStatusBadgeInfo(wf.qa)
        let revInfo = reviewStatusBadgeInfo(wf.review)
        qaBadge.update(text: qaInfo.0, tint: qaInfo.1)
        reviewBadge.update(text: revInfo.0, tint: revInfo.1)
        notesBadge.update(text: "\(openNotes) 条未解决批注", tint: openNotes > 0 ? .systemOrange : .systemGreen)

        assets = store.resolvedAssets(for: item.id)
        mediaDependentControls.forEach { $0.isHidden = assets.isEmpty }
        if selectedAssetPath == nil || !assets.contains(where: { $0.resolvedPath == selectedAssetPath }) {
            selectedAssetPath = assets.first(where: { !$0.resolvedPath.isEmpty })?.resolvedPath
        }
        assetStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if assets.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(
                symbol: "doc.badge.plus",
                title: "暂无关联素材",
                subtitle: "导入本地 MP4 / MOV 成片或扫描项目目录即可开始审片。",
                actionTitle: "关联本地视频…",
                target: self,
                action: #selector(importAssetTapped)
            ), to: assetStack)
            showPreview(path: nil)
        } else {
            for (idx, asset) in assets.enumerated() {
                let rowCard = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
                rowCard.isSelectedCard = (!asset.resolvedPath.isEmpty && asset.resolvedPath == selectedAssetPath)
                let roleBadge = PillBadgeView(text: asset.role, tint: .systemIndigo)
                let btn = NSButton(title: asset.displayName, target: self, action: #selector(selectAssetTapped(_:)))
                btn.isBordered = false
                btn.alignment = .left
                btn.lineBreakMode = .byTruncatingMiddle
                btn.setContentCompressionResistancePriority(.init(249), for: .horizontal)
                btn.font = .systemFont(ofSize: 12, weight: .medium)
                btn.toolTip = asset.resolvedPath
                btn.tag = idx
                let r = NSStackView(views: [roleBadge, btn])
                r.orientation = .horizontal
                r.alignment = .centerY
                r.spacing = 6
                PanelUI.pin(r, inside: rowCard, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
                PanelUI.addFullWidthRow(rowCard, to: assetStack)
            }
            showPreview(path: selectedAssetPath)
        }

        notesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if item.reviewNotes.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(
                symbol: "text.bubble",
                title: "暂无时间码批注",
                subtitle: "输入 mm:ss 或在播放成片时点击「@ 当前时间点」即可定位记录。",
                actionTitle: "在当前时间码记一条",
                target: self,
                action: #selector(focusNoteComposerTapped)
            ), to: notesStack)
        } else {
            for (idx, n) in item.reviewNotes.enumerated() {
                let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
                let seekBtn = PanelUI.makeActionButton("▶ \(n.formattedTimecode)", target: self, action: #selector(seekToNoteTapped(_:)), prominent: false)
                seekBtn.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
                seekBtn.toolTip = "点击跳转到 \(n.formattedTimecode) 播放"
                seekBtn.tag = idx
                let catBadge = PillBadgeView(text: n.category, tint: .systemPurple)
                let text = NSTextField(labelWithString: n.note)
                text.font = .systemFont(ofSize: 12)
                text.textColor = n.resolved ? .secondaryLabelColor : .labelColor
                let toggleBtn = PanelUI.makeActionButton(n.resolved ? "已解决 ✓" : "待修改", target: self, action: #selector(toggleNoteTapped(_:)), prominent: !n.resolved)
                toggleBtn.tag = idx
                let row = NSStackView(views: [seekBtn, catBadge, text, NSView(), toggleBtn])
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 6
                PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
                PanelUI.addFullWidthRow(card, to: notesStack)
            }
        }
    }

    func showPreview(path: String?) {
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
        } else if ["png", "jpg", "jpeg", "webp", "heic", "gif"].contains(ext), let img = NSImage(contentsOf: url) {
            stopAndClearPlayer()
            imagePreview.image = img
            imagePreview.isHidden = false
        } else if let str = try? String(contentsOf: url, encoding: .utf8) {
            stopAndClearPlayer()
            textPreview.string = String(str.prefix(20_000))
            textScroll.isHidden = false
        } else {
            stopAndClearPlayer()
            showPlayerError(title: "暂不支持预览该文件", detail: "「\(url.lastPathComponent)」不是可播放的音视频或图片文件。", buttonTitle: "重新关联媒体文件…")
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
