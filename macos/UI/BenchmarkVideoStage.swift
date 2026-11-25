import AppKit
import AVFoundation
import AVKit
import UniformTypeIdentifiers

/// 16:9 breakdown player stage for 对标: plays downloaded/imported local video with speed control (0.5×–2×),
/// ±3s scrubbing, live clock readout, and ⌘T timestamp insertion; falls back to a slim progress or action/drop strip
/// when downloading, pending, or failed so notes remain immediately reachable.
final class BenchmarkVideoStage: NSView {
    static let rates: [(Float, String)] = [(0.5, "0.5×"), (1.0, "1×"), (1.25, "1.25×"), (1.5, "1.5×"), (2.0, "2×")]
    static let videoTypes: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .video]

    var onDownloadRequested: (() -> Void)?
    var onCancelDownload: (() -> Void)?
    var onImportVideo: ((URL) -> Void)?
    var onRemoveLocalVideo: (() -> Void)?
    var onInsertTimestamp: ((Double) -> Void)?

    let playerView = AVPlayerView()
    private let surface = ThemedLayerView()
    private let stripRow = NSStackView()
    private let stripGlyph = NSImageView()
    private let stripTitle = NSTextField(labelWithString: "")
    private let stripSubtitle = PanelUI.makeInlineCaption("", size: 11.5, horizontalCompression: .defaultLow)
    private let stripProgressBar = ReviewProgressBar()
    private let stripActionHost = NSStackView()

    private let controlsRow = NSStackView()
    private lazy var speedControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: Self.rates.map(\.1), trackingMode: .selectOne, target: self, action: #selector(speedChanged))
        control.controlSize = .small
        control.selectedSegment = 1
        control.setAccessibilityLabel("播放倍速")
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }()
    private lazy var backButton = PanelUI.makePillButton("-3秒", symbol: "gobackward.5", target: self, action: #selector(backTapped),
                                                         tint: .secondaryLabelColor, style: .quiet)
    private lazy var forwardButton = PanelUI.makePillButton("+3秒", symbol: "goforward.5", target: self, action: #selector(forwardTapped),
                                                            tint: .secondaryLabelColor, style: .quiet)
    private let clockLabel: NSTextField = {
        let label = NSTextField(labelWithString: "00:00 / 00:00")
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()
    private lazy var stampButton: PillButton = {
        let btn = PanelUI.makePillButton("插时间码", symbol: "bookmark.fill", target: self, action: #selector(stampTapped),
                                         tint: BrandGlyphs.gradient(for: .benchmarks).0, style: .tinted)
        btn.toolTip = "把当前播放时间码写入拆解笔记（快捷键 ⌘T）"
        return btn
    }()

    private let fileRow = NSStackView()
    private let fileLabel = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .defaultLow)

    private var videoHeightConstraints: [NSLayoutConstraint] = []
    private var stripHeightConstraint: NSLayoutConstraint!
    private var controlsBottomConstraint: NSLayoutConstraint!
    private var surfaceBottomConstraint: NSLayoutConstraint!

    private var configured = false
    private var shownVideoID: String?
    private var shownFileURL: URL?
    private var currentDuration: Double = 0
    private var currentPlaybackRate: Float = 1.0
    private var timeObserver: Any?
    private weak var observedPlayer: AVPlayer?
    private var dragging = false { didSet { if dragging != oldValue { updateSurface(animated: true) } } }
    private var targets: [ClosureTarget] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier("benchmark.stage")
        buildUI()
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let observer = timeObserver, let player = observedPlayer {
            player.removeTimeObserver(observer)
        }
    }

    var isPlayingVideoForTest: Bool { !playerView.isHidden && playerView.player != nil }
    var currentTimeSeconds: Double {
        guard let player = playerView.player else { return 0 }
        let seconds = CMTimeGetSeconds(player.currentTime())
        return seconds.isFinite && seconds >= 0 ? seconds : 0
    }
    var selectedRateForTest: Float { currentPlaybackRate }

    private func buildUI() {
        surface.cornerRadiusValue = ThemeTokens.Radius.lg
        surface.borderWidthValue = 1
        updateSurface()

        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = true
        playerView.wantsLayer = true
        playerView.layer?.cornerRadius = ThemeTokens.Radius.lg
        playerView.layer?.masksToBounds = true

        stripGlyph.symbolConfiguration = .init(pointSize: 18, weight: .regular)
        stripGlyph.contentTintColor = SketchStyle.ink
        stripGlyph.setContentHuggingPriority(.required, for: .horizontal)
        stripTitle.font = ThemeTokens.Typography.listTitle
        stripTitle.lineBreakMode = .byTruncatingTail
        stripTitle.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        stripSubtitle.lineBreakMode = .byTruncatingTail
        stripSubtitle.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        stripProgressBar.isHidden = true
        stripActionHost.orientation = .horizontal
        stripActionHost.alignment = .centerY
        stripActionHost.spacing = 8
        stripActionHost.setContentHuggingPriority(.required, for: .horizontal)
        stripActionHost.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stripText = NSStackView(views: [stripTitle, stripSubtitle, stripProgressBar])
        stripText.orientation = .vertical
        stripText.alignment = .leading
        stripText.spacing = 3
        stripText.detachesHiddenViews = true
        stripText.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        stripText.setContentHuggingPriority(.init(1), for: .horizontal)
        stripProgressBar.widthAnchor.constraint(equalTo: stripText.widthAnchor).isActive = true

        [stripGlyph, stripText, stripActionHost].forEach(stripRow.addArrangedSubview)
        stripRow.orientation = .horizontal
        stripRow.alignment = .centerY
        stripRow.spacing = 12

        backButton.toolTip = "快退 3 秒"
        forwardButton.toolTip = "快进 3 秒"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        [speedControl, backButton, forwardButton, clockLabel, spacer, stampButton].forEach(controlsRow.addArrangedSubview)
        controlsRow.orientation = .horizontal
        controlsRow.alignment = .centerY
        controlsRow.spacing = 6
        controlsRow.setClippingResistancePriority(.defaultLow, for: .horizontal)

        let reveal = PanelUI.makeInlineButton("在访达中显示", target: self, action: #selector(revealTapped))
        let replace = PanelUI.makeInlineButton("替换本地视频…", target: self, action: #selector(chooseLocalTapped))
        let freeSpace = PanelUI.makeInlineButton("删本地视频", target: self, action: #selector(removeLocalTapped))
        freeSpace.contentTintColor = .secondaryLabelColor
        freeSpace.toolTip = "删除本地 MP4 释放空间；拆解笔记、逐字稿与 AI 拆解都会保留"
        let fileSpacer = NSView()
        fileSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        fileLabel.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        [fileLabel, fileSpacer, reveal, replace, freeSpace].forEach(fileRow.addArrangedSubview)
        fileRow.orientation = .horizontal
        fileRow.alignment = .centerY
        fileRow.spacing = 10

        [surface, playerView, stripRow, controlsRow, fileRow].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        let ratio = surface.heightAnchor.constraint(equalTo: surface.widthAnchor, multiplier: 9.0 / 16.0)
        ratio.priority = .defaultHigh
        videoHeightConstraints = [
            ratio,
            surface.heightAnchor.constraint(lessThanOrEqualToConstant: 430),
            surface.heightAnchor.constraint(greaterThanOrEqualToConstant: 210),
        ]
        stripHeightConstraint = surface.heightAnchor.constraint(equalToConstant: 72)
        controlsBottomConstraint = fileRow.bottomAnchor.constraint(equalTo: bottomAnchor)
        surfaceBottomConstraint = surface.bottomAnchor.constraint(equalTo: bottomAnchor)

        NSLayoutConstraint.activate(videoHeightConstraints + [
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            playerView.topAnchor.constraint(equalTo: surface.topAnchor),
            playerView.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            playerView.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            stripRow.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 16),
            stripRow.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -16),
            stripRow.centerYAnchor.constraint(equalTo: surface.centerYAnchor),
            controlsRow.topAnchor.constraint(equalTo: surface.bottomAnchor, constant: 8),
            controlsRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            controlsRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            fileRow.topAnchor.constraint(equalTo: controlsRow.bottomAnchor, constant: 4),
            fileRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            fileRow.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    func show(video: BenchmarkVideo, fileURL: URL?, liveProgress: BenchmarkDownloadProgress?) {
        let onDisk = fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let downloading = liveProgress != nil || video.downloadState == .downloading
        let samePlayer = configured && shownVideoID == video.id && shownFileURL == fileURL && onDisk && !downloading && playerView.player != nil
        currentDuration = video.durationSeconds ?? 0
        if samePlayer {
            updateFileCaption(video: video, fileURL: fileURL)
            return
        }
        configured = true
        shownVideoID = video.id

        if onDisk, !downloading, let fileURL {
            if shownFileURL != fileURL || playerView.player == nil {
                loadPlayer(url: fileURL)
            }
            shownFileURL = fileURL
            updateFileCaption(video: video, fileURL: fileURL)
            setMode(playing: true)
            updateClockLabel(current: currentTimeSeconds)
            return
        }

        clearPlayer()
        shownFileURL = nil
        setMode(playing: false)
        renderStrip(video: video, liveProgress: liveProgress)
    }

    func updateLiveProgress(_ progress: BenchmarkDownloadProgress) {
        guard playerView.isHidden else { return }
        stripTitle.stringValue = progress.stageText
        stripProgressBar.isHidden = false
        stripProgressBar.fraction = CGFloat(progress.fraction ?? 0.12)
    }

    func seek(to seconds: Double, play: Bool = true) {
        guard let player = playerView.player else { return }
        let clamped = max(0, currentDuration > 0 ? min(seconds, currentDuration) : seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.updateClockLabel(current: clamped)
                if play { player.rate = self.currentPlaybackRate }
            }
        }
    }

    func step(seconds delta: Double) {
        let wasPlaying = (playerView.player?.rate ?? 0) > 0
        seek(to: currentTimeSeconds + delta, play: wasPlaying)
    }

    func setRate(_ rate: Float) {
        currentPlaybackRate = rate
        if let idx = Self.rates.firstIndex(where: { abs($0.0 - rate) < 0.01 }) {
            speedControl.selectedSegment = idx
        }
        if let player = playerView.player, player.rate > 0 {
            player.rate = rate
        }
    }

    func flashStampFeedback() {
        Motion.pop(stampButton, from: 0.90)
    }

    func stop() {
        playerView.player?.pause()
    }

    private func loadPlayer(url: URL) {
        clearPlayer()
        let player = AVPlayer(url: url)
        playerView.player = player
        observedPlayer = player
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let sec = CMTimeGetSeconds(time)
                if let itemDuration = player.currentItem?.duration, itemDuration.isNumeric {
                    let dur = CMTimeGetSeconds(itemDuration)
                    if dur.isFinite && dur > 0 { self.currentDuration = dur }
                }
                self.updateClockLabel(current: sec.isFinite ? max(0, sec) : 0)
            }
        }
    }

    private func clearPlayer() {
        if let observer = timeObserver, let player = observedPlayer {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        observedPlayer = nil
        playerView.player?.pause()
        playerView.player = nil
    }

    private func setMode(playing: Bool) {
        if configured, window != nil, playerView.isHidden == playing {
            Motion.crossfade(self, duration: Motion.reveal, key: "benchmark.stage.mode")
        }
        playerView.isHidden = !playing
        stripRow.isHidden = playing
        controlsRow.isHidden = !playing
        fileRow.isHidden = !playing
        if playing {
            stripHeightConstraint.isActive = false
            surfaceBottomConstraint.isActive = false
            NSLayoutConstraint.activate(videoHeightConstraints)
            controlsBottomConstraint.isActive = true
        } else {
            NSLayoutConstraint.deactivate(videoHeightConstraints)
            controlsBottomConstraint.isActive = false
            stripHeightConstraint.isActive = true
            surfaceBottomConstraint.isActive = true
        }
    }

    private func renderStrip(video: BenchmarkVideo, liveProgress: BenchmarkDownloadProgress?) {
        targets.removeAll()
        stripActionHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let accent = SketchStyle.ink

        if let liveProgress {
            stripGlyph.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: "下载中")
            stripGlyph.contentTintColor = accent
            stripTitle.stringValue = liveProgress.stageText
            stripSubtitle.stringValue = "正在下载本地 MP4 到拉片库，切换其他视频不会中断"
            stripProgressBar.isHidden = false
            stripProgressBar.fraction = CGFloat(liveProgress.fraction ?? 0.12)
            let cancel = PanelUI.makePillButton("取消下载", symbol: "xmark", target: self, action: #selector(cancelDownloadTapped),
                                                tint: .secondaryLabelColor, style: .quiet)
            stripActionHost.addArrangedSubview(cancel)
            return
        }

        stripProgressBar.isHidden = true
        if video.downloadState == .failed {
            stripGlyph.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "下载失败")
            stripGlyph.contentTintColor = .systemOrange
            stripTitle.stringValue = "本地视频暂未下载成功"
            stripSubtitle.stringValue = video.downloadError ?? "请重试下载，或拖入、导入已下载的本地 MP4"
            stripSubtitle.textColor = .systemOrange
        } else {
            stripGlyph.image = NSImage(systemSymbolName: "film.stack", accessibilityDescription: "准备下载")
            stripGlyph.contentTintColor = accent
            stripTitle.stringValue = "下载本地 MP4 或拖入视频开始拉片"
            stripSubtitle.stringValue = Self.pendingStripSubtitle(for: video.platform)
            stripSubtitle.textColor = .secondaryLabelColor
        }

        let downloadBtn = PanelUI.makePillButton(video.downloadState == .failed ? "重试下载" : "下载视频",
                                                 symbol: "arrow.down.circle", target: self, action: #selector(downloadTapped),
                                                 tint: accent, style: .tinted)
        let importBtn = PanelUI.makePillButton("导入本地…", symbol: "folder", target: self, action: #selector(chooseLocalTapped),
                                               tint: .secondaryLabelColor, style: .quiet)
        stripActionHost.addArrangedSubview(downloadBtn)
        stripActionHost.addArrangedSubview(importBtn)
    }

    static func pendingStripSubtitle(for platform: String, hasYTDLP: Bool = BenchmarkVideoDownloader.hasYTDLP) -> String {
        if hasYTDLP {
            return "支持倍速回看、±3秒微调、快捷键 ⌘T 记时间码与口播转写"
        }
        if ["抖音", "TikTok", "视频号", "小红书"].contains(platform) {
            return "本机未检测到 yt-dlp：将尝试 TikHub 无水印直链下载，也可拖入本地 MP4"
        }
        return "本机未检测到 yt-dlp，可直接拖入本地 MP4，或运行 brew install yt-dlp"
    }

    private func updateFileCaption(video: BenchmarkVideo, fileURL: URL?) {
        var parts: [String] = []
        if let name = fileURL?.lastPathComponent { parts.append("本地文件：\(name)") }
        if let bytes = video.fileSizeBytes, bytes > 0 {
            let formatted = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            parts.append(formatted)
        }
        fileLabel.stringValue = parts.joined(separator: " · ")
        fileLabel.toolTip = fileURL?.path
    }

    private func updateClockLabel(current: Double) {
        let nowText = BenchmarkTimestamp.formatClock(seconds: current)
        let totalText = currentDuration > 0 ? BenchmarkTimestamp.formatClock(seconds: currentDuration) : "--:--"
        clockLabel.stringValue = "\(nowText) / \(totalText)"
    }

    private func updateSurface(animated: Bool = false) {
        let active = dragging
        surface.dynamicBackgroundProvider = { active ? SketchStyle.inkStrongWash : SketchStyle.cardPaper }
        surface.dynamicBorderProvider = { active ? SketchStyle.inkStrongBorder : SketchStyle.inkBorder }
        if animated, window != nil { surface.animateAppearanceChange(duration: Motion.quick) }
    }

    @objc private func speedChanged() {
        let idx = speedControl.selectedSegment
        guard Self.rates.indices.contains(idx) else { return }
        setRate(Self.rates[idx].0)
    }

    @objc private func backTapped() { step(seconds: -3) }
    @objc private func forwardTapped() { step(seconds: 3) }
    @objc private func stampTapped() {
        flashStampFeedback()
        onInsertTimestamp?(currentTimeSeconds)
    }
    @objc private func downloadTapped() { onDownloadRequested?() }
    @objc private func cancelDownloadTapped() { onCancelDownload?() }
    @objc private func removeLocalTapped() { onRemoveLocalVideo?() }

    @objc private func revealTapped() {
        guard let url = shownFileURL, FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func chooseLocalTapped() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.videoTypes
        panel.allowsMultipleSelection = false
        panel.message = "选择这条对标视频的本地 MP4 或视频文件"
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK, let url = panel.url { self?.onImportVideo?(url) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    private func droppedVideoURL(_ info: NSDraggingInfo) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: Self.videoTypes.map(\.identifier),
        ]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard shownVideoID != nil, droppedVideoURL(sender) != nil else { return [] }
        dragging = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dragging = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragging = false
        guard let url = droppedVideoURL(sender) else { return false }
        onImportVideo?(url)
        return true
    }
}
