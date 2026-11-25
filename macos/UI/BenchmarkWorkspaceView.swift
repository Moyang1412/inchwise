import AppKit

/// 对标（⌘5）: unified benchmark workspace with two left-column modes — 拉片库 (saved benchmark videos for local MP4
/// download, speed/scrub playback, timestamped notes, verbatim transcript, and AI structure breakdown) and 对标博主
/// (followed benchmark accounts across 抖音 · B站 · 小红书 · YouTube with one-click collect & download).
final class BenchmarkWorkspaceView: NSView, NSTextFieldDelegate {
    static let listWidth: CGFloat = 300
    private static let selectedVideoKey = "Inchwise.benchmark.selectedVideo"
    private static let selectedBloggerKey = "Inchwise.benchmark.selectedBlogger"
    private static let sidebarTabKey = "Inchwise.benchmark.sidebarTab"

    enum SidebarTab: Int { case videos = 0, bloggers = 1 }
    enum StudyTab: Int { case notes = 0, transcript = 1, breakdown = 2 }

    let store: WorkspaceStore
    let defaults: UserDefaults
    var onMutated: (() -> Void)?
    var onConvertToSchedule: ((BenchmarkVideo) -> Void)?

    // MARK: Left column
    private let columnTitle = NSTextField(labelWithString: "对标")
    private let columnMeta = PanelUI.makeInlineCaption("", size: 12, horizontalCompression: .defaultLow)
    let quickAddField = SoftTextField()
    let quickAddButton: AccentButton
    let quickStatusLabel = PanelUI.makeCaption("", size: 11.5)
    lazy var sidebarTabControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: ["拉片库", "对标博主"], trackingMode: .selectOne, target: self, action: #selector(sidebarTabChanged))
        control.controlSize = .small
        control.selectedSegment = defaults.integer(forKey: Self.sidebarTabKey) == 1 ? 1 : 0
        control.setAccessibilityLabel("对标视图切换")
        return control
    }()
    let platformFilterPopup = NSPopUpButton()
    private let bloggerActionsRow = NSStackView()
    lazy var addBloggerButton = PanelUI.makePillButton("添加博主…", symbol: "person.badge.plus",
                                                       target: self, action: #selector(addBloggerTapped),
                                                       tint: BrandGlyphs.gradient(for: .benchmarks).0, style: .tinted)
    lazy var refreshBloggersButton = PanelUI.makePillButton("全部刷新", symbol: "arrow.clockwise",
                                                            target: self, action: #selector(refreshAllBloggersTapped),
                                                            tint: .secondaryLabelColor, style: .quiet)
    private let listScroll: NSScrollView
    private let listStack: NSStackView
    private let listEmpty = NSStackView()

    private(set) var visibleVideos: [BenchmarkVideo] = []
    private(set) var visibleBloggers: [BenchmarkAccount] = []
    private(set) var videoRows: [BenchmarkVideoListRow] = []
    private(set) var bloggerRows: [BenchmarkBloggerListRow] = []

    var selectedVideoID: String? {
        didSet { if selectedVideoID != oldValue { defaults.set(selectedVideoID, forKey: Self.selectedVideoKey) } }
    }
    var selectedBloggerID: String? {
        didSet { if selectedBloggerID != oldValue { defaults.set(selectedBloggerID, forKey: Self.selectedBloggerKey) } }
    }
    var activeSidebarTab: SidebarTab { SidebarTab(rawValue: sidebarTabControl.selectedSegment) ?? .videos }
    var activeStudyTab: StudyTab = .notes

    // MARK: Right column — Video Breakdown Studio
    let detailScroll: NSScrollView
    let detailStack: NSStackView
    let detailTitleLabel = NSTextField(wrappingLabelWithString: "")
    let detailMetaRow = NSStackView()
    let detailSummaryLabel = SelfSizingWrapLabel(wrappingLabelWithString: "")
    let detailMetricsRow = NSStackView()
    let videoStage = BenchmarkVideoStage()

    lazy var studyTabControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: ["拆解笔记", "口播逐字稿", "AI 结构拆解"], trackingMode: .selectOne,
                                         target: self, action: #selector(studyTabChanged))
        control.controlSize = .small
        control.selectedSegment = 0
        control.setAccessibilityLabel("学习内容切换")
        return control
    }()
    let savedLabel = PanelUI.makeInlineCaption("", size: 11)
    let studyContentHost = NSStackView()
    let timestampChipsHost = NSStackView()
    let notesEditor = WorkNoteEditor(
        title: "拉片要点",
        placeholder: "边看边记：点「插时间码」或按 ⌘T 标记画面节点，点上方时间码可直接跳回对应帧",
        starters: ["前 3 秒钩子", "节奏转折", "视听亮点", "金句文案", "可复用结构"]
    )
    let transcriptActionRow = NSStackView()
    let transcriptStatusLabel = PanelUI.makeInlineCaption("", size: 11.5, horizontalCompression: .defaultLow)
    let transcriptTextView: NSTextView
    let transcriptScroll: NSScrollView
    let breakdownActionRow = NSStackView()
    let breakdownStatusLabel = PanelUI.makeInlineCaption("", size: 11.5, horizontalCompression: .defaultLow)
    let breakdownTextView: NSTextView
    let breakdownScroll: NSScrollView
    let transcriptPanel = NSStackView()
    let breakdownPanel = NSStackView()
    let notesPanel = NSStackView()

    // MARK: Right column — Blogger Detail & Empty State
    let bloggerDetailScroll: NSScrollView
    let bloggerDetailStack: NSStackView
    let detailEmptyHost = NSView()

    // MARK: Live async task state
    var downloadTasks: [String: Task<Void, Never>] = [:]
    var downloadProgressByID: [String: BenchmarkDownloadProgress] = [:]
    var transcribeTasks: [String: Task<Void, Never>] = [:]
    var transcribeStatusByID: [String: String] = [:]
    var breakdownTasks: [String: Task<Void, Never>] = [:]
    var breakdownStatusByID: [String: String] = [:]
    var bloggerBusy = false
    var bloggerStatus = ""
    var actionTargets: [ClosureTarget] = []
    var bloggerTargets: [ClosureTarget] = []
    var chipTargets: [ClosureTarget] = []

    // MARK: Note auto-save state
    var saveTimer: DispatchSourceTimer?
    var loadedNoteVideoID: String?
    var noteBaseline = ""
    var quickCollectTask: Task<Void, Never>?
    var addBloggerSheet: BenchmarkAccountAddSheet?

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        self.quickAddButton = AccentButton(title: "添加", target: nil, action: nil)
        (listScroll, listStack) = PanelUI.makeScrollStack(spacing: 4, insets: NSEdgeInsets(top: 6, left: 10, bottom: 12, right: 10))
        (detailScroll, detailStack) = PanelUI.makeScrollStack(spacing: 14, insets: NSEdgeInsets(top: 20, left: 24, bottom: 24, right: 24), maximumWidth: 860)
        (bloggerDetailScroll, bloggerDetailStack) = PanelUI.makeScrollStack(spacing: 14, insets: NSEdgeInsets(top: 20, left: 24, bottom: 24, right: 24), maximumWidth: 860)
        (transcriptScroll, transcriptTextView) = PanelUI.makeTextView(inset: NSSize(width: 8, height: 10), lineSpacing: 5, paragraphSpacing: 8)
        (breakdownScroll, breakdownTextView) = PanelUI.makeTextView(inset: NSSize(width: 8, height: 10), lineSpacing: 5, paragraphSpacing: 8)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("benchmark-studio")
        selectedVideoID = defaults.string(forKey: Self.selectedVideoKey)
        selectedBloggerID = defaults.string(forKey: Self.selectedBloggerKey)
        buildLayout()
        buildVideoDetail()
        buildStudyPanels()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        saveTimer?.cancel()
        quickCollectTask?.cancel()
        downloadTasks.values.forEach { $0.cancel() }
        transcribeTasks.values.forEach { $0.cancel() }
        breakdownTasks.values.forEach { $0.cancel() }
    }

    private func buildLayout() {
        columnTitle.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        columnMeta.textColor = .secondaryLabelColor
        let titleRow = NSStackView(views: [columnTitle, NSView(), columnMeta])
        titleRow.alignment = .firstBaseline

        quickAddField.placeholderString = "粘贴抖音、TikTok、B站、小红书、YouTube 或视频号链接…"
        quickAddField.delegate = self
        quickAddField.setAccessibilityLabel("粘贴对标视频链接")
        quickAddField.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        quickAddButton.target = self
        quickAddButton.action = #selector(quickAddTapped)
        quickAddButton.toolTip = "解析链接并自动下载到本地拉片库"
        quickAddButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        quickAddButton.setContentHuggingPriority(.required, for: .horizontal)
        quickAddButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let quickRow = NSStackView(views: [quickAddField, quickAddButton])
        quickRow.alignment = .centerY
        quickRow.spacing = 6

        quickStatusLabel.isHidden = true
        quickStatusLabel.maximumNumberOfLines = 2

        platformFilterPopup.controlSize = .small
        platformFilterPopup.addItems(withTitles: ["全部平台", "抖音", "TikTok", "B站", "小红书", "YouTube", "视频号"])
        platformFilterPopup.target = self
        platformFilterPopup.action = #selector(platformFilterChanged)
        platformFilterPopup.setAccessibilityLabel("按平台筛选")
        platformFilterPopup.setContentHuggingPriority(.required, for: .horizontal)

        let filterRow = NSStackView(views: [sidebarTabControl, NSView(), platformFilterPopup])
        filterRow.alignment = .centerY
        filterRow.spacing = 6

        bloggerActionsRow.orientation = .horizontal
        bloggerActionsRow.alignment = .centerY
        bloggerActionsRow.spacing = 8
        bloggerActionsRow.addArrangedSubview(addBloggerButton)
        bloggerActionsRow.addArrangedSubview(refreshBloggersButton)
        bloggerActionsRow.addArrangedSubview(NSView())
        bloggerActionsRow.isHidden = true

        let header = NSStackView(views: [titleRow, quickRow, quickStatusLabel, filterRow, bloggerActionsRow])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 8
        header.detachesHiddenViews = true
        header.edgeInsets = NSEdgeInsets(top: 18, left: 16, bottom: 8, right: 14)
        for row in [titleRow, quickRow, quickStatusLabel, filterRow, bloggerActionsRow] {
            row.widthAnchor.constraint(equalTo: header.widthAnchor, constant: -30).isActive = true
        }

        let leftColumn = NSView()
        let hairline = ThemedLayerView()
        hairline.dynamicBackgroundProvider = { ThemeTokens.hairlineBorder }
        [header, listScroll, leftColumn, hairline, detailScroll, bloggerDetailScroll, detailEmptyHost].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        leftColumn.addSubview(header)
        leftColumn.addSubview(listScroll)
        addSubview(leftColumn)
        addSubview(hairline)
        addSubview(detailScroll)
        addSubview(bloggerDetailScroll)
        addSubview(detailEmptyHost)

        NSLayoutConstraint.activate([
            leftColumn.topAnchor.constraint(equalTo: topAnchor),
            leftColumn.leadingAnchor.constraint(equalTo: leadingAnchor),
            leftColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
            leftColumn.widthAnchor.constraint(equalToConstant: Self.listWidth),
            header.topAnchor.constraint(equalTo: leftColumn.topAnchor),
            header.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            listScroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            listScroll.bottomAnchor.constraint(equalTo: leftColumn.bottomAnchor),

            hairline.leadingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.widthAnchor.constraint(equalToConstant: 0.5),

            detailScroll.topAnchor.constraint(equalTo: topAnchor),
            detailScroll.leadingAnchor.constraint(equalTo: hairline.trailingAnchor),
            detailScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailScroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            bloggerDetailScroll.topAnchor.constraint(equalTo: topAnchor),
            bloggerDetailScroll.leadingAnchor.constraint(equalTo: hairline.trailingAnchor),
            bloggerDetailScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            bloggerDetailScroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            detailEmptyHost.leadingAnchor.constraint(equalTo: hairline.trailingAnchor),
            detailEmptyHost.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailEmptyHost.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -32),
        ])

        listEmpty.orientation = .vertical
        listEmpty.alignment = .leading
        listEmpty.spacing = 8
        listEmpty.edgeInsets = NSEdgeInsets(top: 12, left: 8, bottom: 0, right: 8)
    }

    private func buildVideoDetail() {
        detailTitleLabel.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        detailTitleLabel.maximumNumberOfLines = 2
        detailTitleLabel.lineBreakMode = .byTruncatingTail
        detailTitleLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        detailMetaRow.orientation = .horizontal
        detailMetaRow.alignment = .centerY
        detailMetaRow.spacing = 8

        detailSummaryLabel.font = NSFont.systemFont(ofSize: 12)
        detailSummaryLabel.textColor = .secondaryLabelColor
        detailSummaryLabel.maximumNumberOfLines = 3
        detailSummaryLabel.lineBreakMode = .byTruncatingTail
        detailSummaryLabel.cell?.truncatesLastVisibleLine = true
        detailSummaryLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        detailMetricsRow.orientation = .horizontal
        detailMetricsRow.distribution = .fillEqually
        detailMetricsRow.alignment = .top
        detailMetricsRow.spacing = ThemeTokens.Spacing.sm

        videoStage.onDownloadRequested = { [weak self] in
            if let id = self?.selectedVideoID { self?.startDownload(videoID: id) }
        }
        videoStage.onCancelDownload = { [weak self] in
            if let id = self?.selectedVideoID { self?.cancelDownload(videoID: id) }
        }
        videoStage.onImportVideo = { [weak self] url in
            if let id = self?.selectedVideoID { self?.attachLocalVideo(videoID: id, url: url) }
        }
        videoStage.onRemoveLocalVideo = { [weak self] in
            if let id = self?.selectedVideoID { self?.confirmRemoveLocalVideo(videoID: id) }
        }
        videoStage.onInsertTimestamp = { [weak self] seconds in
            self?.insertTimestampIntoNotes(seconds: seconds)
        }

        let studyHeader = NSStackView(views: [studyTabControl, NSView(), savedLabel])
        studyHeader.orientation = .horizontal
        studyHeader.alignment = .centerY
        studyHeader.spacing = 8
        savedLabel.textColor = .tertiaryLabelColor

        studyContentHost.orientation = .vertical
        studyContentHost.alignment = .leading
        studyContentHost.spacing = 10
        studyContentHost.detachesHiddenViews = true

        for view in [detailTitleLabel, detailMetaRow, detailSummaryLabel, detailMetricsRow, videoStage, studyHeader, studyContentHost] as [NSView] {
            PanelUI.addFullWidthRow(view, to: detailStack)
        }
        detailStack.setCustomSpacing(6, after: detailTitleLabel)
        detailStack.setCustomSpacing(10, after: detailMetaRow)
        detailStack.setCustomSpacing(12, after: detailSummaryLabel)
        detailStack.setCustomSpacing(16, after: detailMetricsRow)
        detailStack.setCustomSpacing(20, after: videoStage)
        detailStack.setCustomSpacing(10, after: studyHeader)
    }

    // MARK: Reload & Navigation

    var selectedPlatformFilter: String? {
        guard platformFilterPopup.indexOfSelectedItem > 0 else { return nil }
        return platformFilterPopup.titleOfSelectedItem
    }

    var selectedVideo: BenchmarkVideo? { selectedVideoID.flatMap(store.benchmarkVideo(id:)) }
    var selectedBlogger: BenchmarkAccount? { selectedBloggerID.flatMap { id in store.benchmarkAccounts().first { $0.id == id } } }

    func reload() {
        let allVideos = store.benchmarkVideos()
        let allBloggers = store.benchmarkAccounts()
        sidebarTabControl.setLabel(allVideos.isEmpty ? "拉片库" : "拉片库 \(allVideos.count)", forSegment: 0)
        sidebarTabControl.setLabel(allBloggers.isEmpty ? "对标博主" : "对标博主 \(allBloggers.count)", forSegment: 1)

        let filter = selectedPlatformFilter
        visibleVideos = store.benchmarkVideos(platform: filter)
        visibleBloggers = store.benchmarkAccounts(platform: filter)

        let showingBloggers = activeSidebarTab == .bloggers
        bloggerActionsRow.isHidden = !showingBloggers
        columnTitle.stringValue = showingBloggers ? "对标博主" : "拉片库"
        columnMeta.stringValue = showingBloggers
            ? (visibleBloggers.isEmpty ? "" : "\(visibleBloggers.count) 位博主")
            : (visibleVideos.isEmpty ? "" : "\(visibleVideos.count) 条视频")

        if selectedVideoID.flatMap(store.benchmarkVideo(id:)) == nil { selectedVideoID = visibleVideos.first?.id }
        if selectedBlogger == nil { selectedBloggerID = visibleBloggers.first?.id }

        renderLeftList()
        if showingBloggers {
            videoStage.stop()
            detailScroll.isHidden = true
            renderBloggerDetail()
        } else {
            bloggerDetailScroll.isHidden = true
            renderVideoDetail()
        }
    }

    func openVideo(_ videoID: String) {
        guard store.benchmarkVideo(id: videoID) != nil else { return }
        guard commitNotes() || videoID == loadedNoteVideoID else { return }
        if sidebarTabControl.selectedSegment != SidebarTab.videos.rawValue {
            sidebarTabControl.selectedSegment = SidebarTab.videos.rawValue
            defaults.set(SidebarTab.videos.rawValue, forKey: Self.sidebarTabKey)
        }
        let switched = selectedVideoID != videoID
        selectedVideoID = videoID
        if !visibleVideos.contains(where: { $0.id == videoID }) { platformFilterPopup.selectItem(at: 0) }
        reload()
        if switched, window != nil { Motion.crossfade(detailScroll, duration: Motion.quick, key: "benchmark.switch") }
    }

    func selectSidebarTab(_ tab: SidebarTab) {
        guard commitNotes() else { return }
        sidebarTabControl.selectedSegment = tab.rawValue
        defaults.set(tab.rawValue, forKey: Self.sidebarTabKey)
        if window != nil { Motion.crossfade(listScroll, duration: Motion.quick, key: "benchmark.tab") }
        reload()
    }

    private func renderLeftList() {
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        listEmpty.arrangedSubviews.forEach { $0.removeFromSuperview() }
        videoRows.removeAll()
        bloggerRows.removeAll()

        if activeSidebarTab == .bloggers {
            guard !visibleBloggers.isEmpty else {
                let art = LineArtView(.works, tint: BrandGlyphs.gradient(for: .benchmarks).0, size: CGSize(width: 108, height: 76))
                listEmpty.addArrangedSubview(art)
                listEmpty.addArrangedSubview(PanelUI.makeCaption(
                    selectedPlatformFilter == nil ? "添加同赛道对标博主，跟踪他们的近期作品并一键收进拉片台。" : "这个平台下还没有对标博主。", size: 12))
                PanelUI.addFullWidthRow(listEmpty, to: listStack)
                return
            }
            for account in visibleBloggers {
                let row = BenchmarkBloggerListRow(summary: store.benchmarkSummary(account))
                row.isSelectedRow = account.id == selectedBloggerID
                row.onActivate = { [weak self] in
                    guard let self else { return }
                    let changed = self.selectedBloggerID != account.id
                    self.selectedBloggerID = account.id
                    self.bloggerRows.forEach { $0.isSelectedRow = $0.summary.account.id == account.id }
                    if changed, self.window != nil { Motion.crossfade(self.bloggerDetailScroll, duration: Motion.quick, key: "benchmark.blogger") }
                    self.renderBloggerDetail()
                }
                bloggerRows.append(row)
                PanelUI.addFullWidthRow(row, to: listStack)
            }
            return
        }

        guard !visibleVideos.isEmpty else {
            let art = LineArtView(.fetching, tint: BrandGlyphs.gradient(for: .benchmarks).0, size: CGSize(width: 108, height: 76))
            listEmpty.addArrangedSubview(art)
            listEmpty.addArrangedSubview(PanelUI.makeCaption(
                selectedPlatformFilter == nil
                    ? "在上方粘贴一条抖音、TikTok、B站、小红书、YouTube 或视频号视频链接，自动下载到本地开始拉片拆解。"
                    : "这个平台下还没有收藏对标视频。", size: 12))
            PanelUI.addFullWidthRow(listEmpty, to: listStack)
            return
        }
        let rowWidth = Self.listWidth - 20
        for video in visibleVideos {
            let row = BenchmarkVideoListRow(video: video, liveProgress: downloadProgressByID[video.id],
                                            hasLocalFile: store.benchmarkVideoHasLocalFile(video), rowWidth: rowWidth)
            row.isSelectedRow = video.id == selectedVideoID
            row.onActivate = { [weak self] in self?.openVideo(video.id) }
            videoRows.append(row)
            PanelUI.addFullWidthRow(row, to: listStack)
        }
    }

    @objc private func sidebarTabChanged() {
        selectSidebarTab(activeSidebarTab)
    }

    @objc private func platformFilterChanged() {
        if window != nil { Motion.crossfade(listScroll, duration: Motion.quick, key: "benchmark.filter") }
        reload()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === quickAddField, commandSelector == #selector(insertNewline(_:)) {
            quickAddTapped()
            return true
        }
        return false
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125: stepList(1)
        case 126: stepList(-1)
        default: super.keyDown(with: event)
        }
    }

    private func stepList(_ delta: Int) {
        if activeSidebarTab == .bloggers {
            guard !visibleBloggers.isEmpty else { return }
            let idx = visibleBloggers.firstIndex { $0.id == selectedBloggerID } ?? (delta > 0 ? -1 : visibleBloggers.count)
            let next = min(max(idx + delta, 0), visibleBloggers.count - 1)
            if next != idx {
                selectedBloggerID = visibleBloggers[next].id
                bloggerRows.forEach { $0.isSelectedRow = $0.summary.account.id == selectedBloggerID }
                renderBloggerDetail()
            }
            return
        }
        guard !visibleVideos.isEmpty else { return }
        let idx = visibleVideos.firstIndex { $0.id == selectedVideoID } ?? (delta > 0 ? -1 : visibleVideos.count)
        let next = min(max(idx + delta, 0), visibleVideos.count - 1)
        if next != idx { openVideo(visibleVideos[next].id) }
    }
}
