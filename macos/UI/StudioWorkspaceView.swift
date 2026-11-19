import AppKit

final class StudioWorkspaceView: NSView {
    let store: WorkspaceStore
    var onMutated: (() -> Void)?
    var onNewIdea: (() -> Void)?

    let editorToolbar = NSStackView()
    private lazy var editorToolbarHeight = editorToolbar.heightAnchor.constraint(equalToConstant: Self.headerHeight)
    private lazy var editorTop = tabContainer.topAnchor.constraint(equalTo: editorToolbar.bottomAnchor, constant: 8)
    private(set) var isWritingFocused = false
    private lazy var emptySelectionView = PanelUI.makeEmptyState(
        symbol: "text.alignleft", brand: .studio, title: "选一条内容开始写", subtitle: "从左侧列表选择，或新建一条",
        actionTitle: "新建选题", target: self, action: #selector(newIdeaTapped)
    )

    let seg = NSSegmentedControl(labels: ["脚本", "包装", "分镜", "版本"], trackingMode: .selectOne, target: nil, action: nil)
    let titleField = NSTextField()
    let metaLabel = NSTextField(labelWithString: "")
    let rhythmRail = StudioRhythmRail()
    lazy var rhythmToggle = PanelUI.makeInlineButton("节奏", target: self, action: #selector(toggleRhythmRailTapped))
    lazy var rhythmRailWidthConstraint = rhythmRail.widthAnchor.constraint(equalToConstant: Self.rhythmRailWidth)
    let statusGuide = NSLayoutGuide()
    lazy var statusGuideTrailing = statusGuide.trailingAnchor.constraint(equalTo: trailingAnchor)
    let tabContainer = NSView()
    let statusSpinner = NSProgressIndicator()
    let statusHintLabel = PanelUI.makeCaption("已保存")
    let generationStatus = NSStackView()
    let pacingControls = NSStackView()
    let statusBar = NSStackView()
    lazy var statusDetailsButton = PanelUI.makeInlineButton("未保存", target: self, action: #selector(showSaveDetails(_:)))
    let pacePopover = NSPopover()
    let saveDetailsPopover = NSPopover()

    // Tab 0: Script & Pacing
    let scriptTab = NSView()
    let mythField = NSTextField()
    let hookField = NSTextField()
    let summaryFields = NSStackView()
    let scriptHeader = NSView()
    lazy var summaryToggle = PanelUI.makeInlineButton("提要", target: self, action: #selector(toggleSummary))
    static let summaryCollapsedKey = "CutLoomStudioSummaryCollapsed"
    let wpmSlider = NSSlider(value: 240, minValue: 150, maxValue: 360, target: nil, action: nil)
    let pacingLabel = NSTextField(labelWithString: "")
    lazy var paceButton = PanelUI.makeInlineButton("240 字/分", target: self, action: #selector(showPacePopover(_:)))
    let paceNote = PanelUI.makeCaption("", size: 11)
    lazy var durationTargetButton = PanelUI.makeInlineButton("时长目标", target: self, action: #selector(showDurationTargetMenu(_:)))
    let qaBadge = PillBadgeView(text: "", tint: .systemOrange)
    let qaBanner = NSView()
    let qaBannerLabel = PanelUI.makeCaption("", size: 12)
    let scriptEditorHost = NSView()
    lazy var scriptEmptyOverlay = PanelUI.makeEmptyState(
        symbol: "text.alignleft", brand: .studio,
        title: "还没有口播正文",
        subtitle: "直接点击此处输入台词（自动保存草稿），或一键生成结构化脚本框架。",
        actionTitle: "用脚本框架开始",
        target: self,
        action: #selector(generateLocalTapped)
    )
    let scriptScroll: NSScrollView
    let scriptTextView: StudioScriptTextView
    var scriptTimingTimer: DispatchSourceTimer?
    static let timeMarksDefaultsKey = "CutLoomStudioTimeMarks"

    // Tab 1: Packaging & Cover Safe Zone
    let packagingTab = NSView()
    let pkgScroll: NSScrollView
    let pkgListStack: NSStackView
    let pkgLabelField = SoftTextField()
    let pkgRatioPopup = SoftPopupButton()
    let pkgTitleField = SoftTextField()
    let pkgCoverField = SoftTextField()
    let pkgHookField = SoftTextField()
    let previewCanvas = PackagingPreviewCanvas()

    // Tab 2: Storyboard
    let storyboardTab = NSView()
    let shotScroll: NSScrollView
    let shotStack: NSStackView
    let shotSummaryBadge = PillBadgeView(text: "0 镜头", tint: .systemIndigo)
    let shotTypePopup = SoftPopupButton()
    let shotVisualField = SoftTextField()
    let shotVoiceField = SoftTextField()
    let shotSecField = SoftTextField()
    let shotAssetField = SoftTextField()

    // Tab 3: Version Diff
    let diffTab = NSView()
    let oldVerPopup = SoftPopupButton()
    let newVerPopup = SoftPopupButton()
    lazy var adoptDiffBtn = PanelUI.makeActionButton("采纳此版本为正文", target: self, action: #selector(adoptDiffVersionTapped), prominent: true)
    let diffStatsLabel = PanelUI.makeCaption("")
    let diffScroll: NSScrollView
    let diffTextView: NSTextView
    var cachedVersions: [(id: String, label: String, text: String)] = []

    var lastLoadedItemID: String?
    var generationActivities: [String: UUID] = [:]
    lazy var cancelGenerationButton = PanelUI.makeActionButton("取消生成", target: self, action: #selector(cancelGenerationTapped))
    var packagingDirty = false
    var scriptDirty = false
    var discardingScriptEdits = false
    lazy var editDrafts = EditDrafts(store: store)
    static let bufferedFields: [(String, WritableKeyPath<ContentItem, String>)] = [
        ("body", \ContentItem.body), ("audienceMyth", \ContentItem.audienceMyth), ("coreHook", \ContentItem.coreHook),
    ]
    var scriptAutoSaveTimer: DispatchSourceTimer?
    static let scriptFontDefaultsKey = "CutLoomStudioScriptFontSize"
    var scriptFontSize: CGFloat

    init(store: WorkspaceStore) {
        self.store = store
        let savedSize = UserDefaults.standard.double(forKey: Self.scriptFontDefaultsKey)
        let initialSize = CGFloat(savedSize > 0 ? min(20, max(13, savedSize)) : 15)
        self.scriptFontSize = initialSize
        (scriptScroll, scriptTextView) = StudioScriptTextView.makeEditor()
        (pkgScroll, pkgListStack) = PanelUI.makeScrollStack(spacing: 8)
        (shotScroll, shotStack) = PanelUI.makeScrollStack(spacing: 8)
        (diffScroll, diffTextView) = PanelUI.makeTextView(editable: false, inset: NSSize(width: 16, height: 14), lineSpacing: 4)
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func buildUI() {
        seg.selectedSegment = 0
        seg.target = self
        seg.action = #selector(tabChanged)
        seg.controlSize = .small
        seg.segmentStyle = .automatic
        seg.translatesAutoresizingMaskIntoConstraints = false
        editorToolbar.translatesAutoresizingMaskIntoConstraints = false
        buildHeader()
        wireRhythmRail()

        tabContainer.translatesAutoresizingMaskIntoConstraints = false
        buildScriptTab()
        buildStatusBar()
        buildPackagingTab()
        buildStoryboardTab()
        buildDiffTab()

        addSubview(editorToolbar)
        addSubview(tabContainer)
        PanelUI.pinFill(emptySelectionView, inside: self)
        updateSelectionVisibility()
        NSLayoutConstraint.activate([
            editorToolbar.topAnchor.constraint(equalTo: topAnchor),
            editorToolbar.leadingAnchor.constraint(equalTo: leadingAnchor),
            editorToolbar.trailingAnchor.constraint(equalTo: trailingAnchor),
            editorToolbarHeight,

            editorTop,
            tabContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            tabContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            tabContainer.bottomAnchor.constraint(equalTo: statusBar.topAnchor, constant: -8),
        ])
        showActiveTab()
    }

    func buildPackagingTab() {
        let left = NSView()
        pkgLabelField.placeholderString = "方案 B：反常识对比"
        pkgRatioPopup.addItems(withTitles: ["3:4", "9:16", "16:9"])
        pkgRatioPopup.target = self
        pkgRatioPopup.action = #selector(packagingFieldEdited)
        pkgTitleField.placeholderString = "信息流展示标题（建议 ≤ 20 字）"
        pkgCoverField.placeholderString = "封面视觉大字（≤ 10 字最佳）"
        pkgHookField.placeholderString = "封面角标 / 前 3 秒副标题"
        [pkgLabelField, pkgTitleField, pkgCoverField, pkgHookField].forEach {
            $0.delegate = self
            $0.target = self
            $0.action = #selector(packagingFieldEdited)
        }

        let topRow = NSStackView(views: [
            PanelUI.makeFormField(label: "方案标签", control: pkgLabelField),
            PanelUI.makeFormField(label: "画幅比例", control: pkgRatioPopup),
        ])
        topRow.orientation = .horizontal
        topRow.spacing = 10
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let fTitle = PanelUI.makeFormField(label: "信息流标题", control: pkgTitleField)
        let fCover = PanelUI.makeFormField(label: "封面视觉大字", control: pkgCoverField)
        let fHook = PanelUI.makeFormField(label: "封面副标 / 开场钩子", control: pkgHookField)
        let addBtn = PanelUI.makeActionButton("保存并预览", target: self, action: #selector(addPackagingTapped))
        addBtn.controlSize = .small
        let sharedCoverNote = PanelUI.makeCaption("同一条目共用右侧封面底图，下方对比多组信息流标题与封面大字", size: 11)
        sharedCoverNote.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let pkgHdrTitle = PanelUI.makeSectionTitle("标题与封面包装方案")
        pkgHdrTitle.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let formStack = NSStackView(views: [pkgHdrTitle, sharedCoverNote, topRow, fTitle, fCover, fHook, addBtn])
        formStack.orientation = .vertical
        formStack.alignment = .leading
        formStack.spacing = 8
        formStack.translatesAutoresizingMaskIntoConstraints = false
        [topRow, fTitle, fCover, fHook].forEach { $0.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true }

        pkgScroll.translatesAutoresizingMaskIntoConstraints = false
        left.addSubview(formStack)
        left.addSubview(pkgScroll)
        NSLayoutConstraint.activate([
            formStack.topAnchor.constraint(equalTo: left.topAnchor, constant: 14),
            formStack.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 14),
            formStack.trailingAnchor.constraint(equalTo: left.trailingAnchor, constant: -14),

            pkgScroll.topAnchor.constraint(equalTo: formStack.bottomAnchor, constant: 12),
            pkgScroll.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 14),
            pkgScroll.trailingAnchor.constraint(equalTo: left.trailingAnchor, constant: -14),
            pkgScroll.bottomAnchor.constraint(equalTo: left.bottomAnchor, constant: -14),
        ])

        let right = NSView()
        let rTitle = PanelUI.makeSectionTitle("手机端安全区预览")
        rTitle.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let upCoverBtn = PanelUI.makeActionButton("上传封面…", target: self, action: #selector(uploadCoverForStudioTapped))
        let syncCoverBtn = PanelUI.makeActionButton("拉取封面", target: self, action: #selector(syncCoverForStudioTapped))
        [upCoverBtn, syncCoverBtn].forEach { $0.controlSize = .small }
        let rHdr = NSStackView(views: [rTitle, NSView(), upCoverBtn, syncCoverBtn])
        rHdr.orientation = .horizontal
        rHdr.alignment = .centerY
        rHdr.spacing = 6
        rHdr.translatesAutoresizingMaskIntoConstraints = false
        previewCanvas.translatesAutoresizingMaskIntoConstraints = false
        previewCanvas.onDropFileURL = { [weak self] url in
            guard let self, let item = self.store.selectedItem else { return }
            self.importStudioCover(id: item.id, url: url)
        }
        right.addSubview(rHdr)
        right.addSubview(previewCanvas)
        NSLayoutConstraint.activate([
            rHdr.topAnchor.constraint(equalTo: right.topAnchor, constant: 12),
            rHdr.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 14),
            rHdr.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -14),
            previewCanvas.topAnchor.constraint(equalTo: rHdr.bottomAnchor, constant: 8),
            previewCanvas.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 12),
            previewCanvas.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -12),
            previewCanvas.bottomAnchor.constraint(equalTo: right.bottomAnchor, constant: -12),
        ])

        left.translatesAutoresizingMaskIntoConstraints = false
        right.translatesAutoresizingMaskIntoConstraints = false
        packagingTab.addSubview(left)
        packagingTab.addSubview(right)
        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: packagingTab.topAnchor),
            left.leadingAnchor.constraint(equalTo: packagingTab.leadingAnchor),
            left.bottomAnchor.constraint(equalTo: packagingTab.bottomAnchor),

            right.topAnchor.constraint(equalTo: packagingTab.topAnchor),
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 12),
            right.trailingAnchor.constraint(equalTo: packagingTab.trailingAnchor),
            right.bottomAnchor.constraint(equalTo: packagingTab.bottomAnchor),
            right.widthAnchor.constraint(equalTo: left.widthAnchor, multiplier: 0.56),
        ])
    }

    func buildStoryboardTab() {
        let card = NSView()
        let splitBoardBtn = PanelUI.makeActionButton("一键拆解分镜", target: self, action: #selector(autoStoryboardTapped))
        splitBoardBtn.controlSize = .small
        let boardTitle = PanelUI.makeSectionTitle("镜头与口播分镜表")
        boardTitle.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let hdr = NSStackView(views: [boardTitle, shotSummaryBadge, NSView(), splitBoardBtn])
        hdr.orientation = .horizontal
        hdr.alignment = .centerY
        hdr.spacing = 8
        hdr.translatesAutoresizingMaskIntoConstraints = false

        shotScroll.translatesAutoresizingMaskIntoConstraints = false

        shotTypePopup.addItems(withTitles: ["特写钩子", "中景口播", "录屏演示", "B-Roll 对比", "收口 CTA"])
        shotVisualField.placeholderString = "画面 / B-Roll 描述"
        shotVoiceField.placeholderString = "对应口播台词"
        shotSecField.placeholderString = "5"
        shotAssetField.placeholderString = "所需素材提示"
        let addBtn = PanelUI.makeActionButton("添加镜头", target: self, action: #selector(addShotTapped))
        addBtn.controlSize = .small

        let row1 = NSStackView(views: [
            PanelUI.makeFormField(label: "景别", control: shotTypePopup),
            PanelUI.makeFormField(label: "画面与构图", control: shotVisualField),
            PanelUI.makeFormField(label: "时长(秒)", control: shotSecField),
        ])
        row1.orientation = .horizontal
        row1.spacing = 8
        shotSecField.widthAnchor.constraint(equalToConstant: 56).isActive = true

        let row2 = NSStackView(views: [
            PanelUI.makeFormField(label: "口播台词", control: shotVoiceField),
            PanelUI.makeFormField(label: "素材提示", control: shotAssetField),
            addBtn,
        ])
        row2.orientation = .horizontal
        row2.alignment = .bottom
        row2.spacing = 8

        let composerBox = NSView()
        composerBox.translatesAutoresizingMaskIntoConstraints = false
        let composerStack = NSStackView(views: [row1, row2])
        composerStack.orientation = .vertical
        composerStack.spacing = 8
        composerStack.alignment = .leading
        row1.widthAnchor.constraint(equalTo: composerStack.widthAnchor).isActive = true
        row2.widthAnchor.constraint(equalTo: composerStack.widthAnchor).isActive = true
        PanelUI.pin(composerStack, inside: composerBox, insets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))

        card.addSubview(hdr)
        card.addSubview(shotScroll)
        card.addSubview(composerBox)
        NSLayoutConstraint.activate([
            hdr.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            hdr.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            hdr.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),

            shotScroll.topAnchor.constraint(equalTo: hdr.bottomAnchor, constant: 10),
            shotScroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            shotScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),

            composerBox.topAnchor.constraint(equalTo: shotScroll.bottomAnchor, constant: 10),
            composerBox.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            composerBox.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            composerBox.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        PanelUI.pinFill(card, inside: storyboardTab)
    }

    func buildDiffTab() {
        let card = NSView()
        oldVerPopup.target = self
        oldVerPopup.action = #selector(refreshDiffTapped)
        newVerPopup.target = self
        newVerPopup.action = #selector(refreshDiffTapped)
        adoptDiffBtn.target = self
        adoptDiffBtn.action = #selector(adoptDiffVersionTapped)

        diffStatsLabel.lineBreakMode = .byTruncatingTail
        diffStatsLabel.maximumNumberOfLines = 1
        diffStatsLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        adoptDiffBtn.controlSize = .small
        let row = NSStackView(views: [
            PanelUI.makeInlineCaption("基准:"), oldVerPopup,
            PanelUI.makeInlineCaption("对比:"), newVerPopup,
            diffStatsLabel, NSView(), adoptDiffBtn,
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        diffScroll.translatesAutoresizingMaskIntoConstraints = false

        let title = PanelUI.makeSectionTitle("脚本版本对比（新增绿底 / 删除红底）")
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        title.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(title)
        card.addSubview(row)
        card.addSubview(diffScroll)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),

            row.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),

            diffScroll.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 10),
            diffScroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            diffScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            diffScroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        PanelUI.pinFill(card, inside: diffTab)
    }

    func showActiveTab() {
        let tabs = [scriptTab, packagingTab, storyboardTab, diffTab]
        let index = tabs.indices.contains(seg.selectedSegment) ? seg.selectedSegment : 0
        let activeTab = tabs[index]
        if activeTab.superview == nil {
            // Keep hidden tabs out of the window's layout calculation while retaining their editor state.
            tabContainer.subviews.forEach { $0.removeFromSuperview() }
            PanelUI.pinFill(activeTab, inside: tabContainer)
        }
        if index != 0 { pacePopover.close() }
        pacingControls.isHidden = index != 0
        updateRhythmRailVisibility()
    }

    override func layout() {
        super.layout()
        updateRhythmRailVisibility()
    }

    func reload() {
        updateSelectionVisibility()
        guard let item = store.selectedItem else {
            clearForEmptySelection()
            return
        }
        setItemControlsEnabled(true)
        let itemSwitched = (lastLoadedItemID != item.id)
        lastLoadedItemID = item.id
        if itemSwitched {
            syncSaveStatus("已保存", color: .tertiaryLabelColor)
            scriptDirty = false
            packagingDirty = false
            pkgLabelField.stringValue = ""
            pkgTitleField.stringValue = ""
            pkgCoverField.stringValue = ""
            pkgHookField.stringValue = ""
            shotVisualField.stringValue = ""
            shotVoiceField.stringValue = ""
            shotAssetField.stringValue = ""
        }
        if itemSwitched || (!scriptDirty && !PanelUI.isEditing(mythField)) {
            mythField.stringValue = item.audienceMyth
        }
        if itemSwitched || (!scriptDirty && !PanelUI.isEditing(hookField)) {
            hookField.stringValue = item.coreHook
        }
        if !scriptDirty { wpmSlider.integerValue = item.wordsPerMinute }
        if itemSwitched || (!scriptDirty && !PanelUI.isEditing(scriptTextView) && scriptTextView.string != item.body) {
            let savedOrigin = scriptScroll.contentView.bounds.origin
            scriptTextView.string = item.body
            applyScriptTypography()
            scriptScroll.contentView.scroll(to: savedOrigin)
            scriptScroll.reflectScrolledClipView(scriptScroll.contentView)
            scriptTextView.invalidateParagraphFocus()
        }
        updateActivityIndicator(for: item)
        updateScriptEmptyOverlay(hasItem: true)
        updatePacingReadout()
        updateQABadge(for: item)

        let selectedPkg = item.packagingOptions.first(where: { $0.isSelected }) ?? item.packagingOptions.first
        previewCanvas.ratio = selectedPkg?.platformRatio ?? pkgRatioPopup.titleOfSelectedItem ?? "3:4"
        previewCanvas.titleText = selectedPkg?.title ?? item.title
        previewCanvas.coverText = selectedPkg?.coverText ?? (pkgCoverField.stringValue.isEmpty ? item.title : pkgCoverField.stringValue)
        previewCanvas.hookText = selectedPkg?.hookText ?? item.coreHook
        previewCanvas.backgroundImage = store.coverImage(for: item)

        reloadPackagingList(item: item)

        shotStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let totalSec = item.storyboardShots.reduce(0) { $0 + $1.seconds }
        shotSummaryBadge.update(text: "\(item.storyboardShots.count) 个镜头 · \(totalSec) 秒", tint: item.storyboardShots.isEmpty ? .secondaryLabelColor : .systemIndigo)
        if item.storyboardShots.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "film.stack", title: "暂无分镜镜头", subtitle: "点击下方按钮从当前脚本一键拆分，或使用底部表单逐镜录入。", actionTitle: "从脚本拆分分镜", target: self, action: #selector(autoStoryboardTapped)), to: shotStack)
        } else {
            for (idx, shot) in item.storyboardShots.enumerated() {
                let rowCard = NSView()
                let numLbl = PillBadgeView(text: String(format: "#%02d", idx + 1), tint: .labelColor)
                let typeLbl = PillBadgeView(text: shot.shotType, tint: .systemPurple)
                let secLbl = PillBadgeView(text: "\(shot.seconds)s", tint: .systemTeal)
                let visualLbl = NSTextField(labelWithString: "画面：\(shot.visual)")
                visualLbl.font = ThemeTokens.Typography.secondary
                visualLbl.lineBreakMode = .byWordWrapping
                visualLbl.maximumNumberOfLines = 2
                visualLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)
                let voiceLbl = PanelUI.makeCaption("口播：\(shot.voice)", size: 12)
                let textCol = NSStackView(views: [visualLbl, voiceLbl])
                textCol.orientation = .vertical
                textCol.alignment = .leading
                textCol.spacing = 3
                let delBtn = PanelUI.makeActionButton("删除", target: self, action: #selector(deleteShotTapped(_:)))
                delBtn.tag = idx
                let r = NSStackView(views: [numLbl, typeLbl, secLbl, textCol, NSView(), delBtn])
                r.orientation = .horizontal
                r.alignment = .centerY
                r.spacing = 8
                PanelUI.pin(r, inside: rowCard, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
                PanelUI.addFullWidthRow(rowCard, to: shotStack)
            }
        }

        cachedVersions = store.draftVersions(for: item.id)
        oldVerPopup.removeAllItems()
        newVerPopup.removeAllItems()
        for v in cachedVersions {
            oldVerPopup.addItem(withTitle: v.label)
            newVerPopup.addItem(withTitle: v.label)
        }
        if cachedVersions.count >= 2 {
            oldVerPopup.selectItem(at: 1)
            newVerPopup.selectItem(at: 0)
        }
        refreshDiffTapped()
        updateHeader(item: item, switched: itemSwitched)
    }

    private func updateSelectionVisibility() {
        let hasSelection = store.selectedItem != nil
        editorToolbar.isHidden = !hasSelection || isWritingFocused
        tabContainer.isHidden = !hasSelection
        statusBar.isHidden = !hasSelection
        emptySelectionView.isHidden = hasSelection
    }

    func setWritingFocus(_ focused: Bool) {
        guard isWritingFocused != focused else { return }
        isWritingFocused = focused
        editorToolbarHeight.constant = focused ? 0 : Self.headerHeight
        editorTop.constant = focused ? 0 : 8
        scriptHeader.isHidden = focused
        applyWritingAids()
        updateRhythmRailVisibility()
        updateSelectionVisibility()
        updateScriptEmptyOverlay(hasItem: store.selectedItem != nil)
        if let item = store.selectedItem { updateQABadge(for: item) }
        if focused {
            seg.selectedSegment = 0
            showActiveTab()
            window?.makeFirstResponder(scriptTextView)
        }
    }

    @objc private func newIdeaTapped() { onNewIdea?() }

    func updateQABadge(for item: ContentItem) {
        guard !isWritingFocused else {
            qaBadge.isHidden = true
            return
        }
        let res = NativeVerification.evaluateCreatorItem(item: item, store: store)
        qaBadge.isHidden = res.errors.isEmpty && res.warnings.isEmpty
        if !res.errors.isEmpty {
            qaBadge.update(text: "\(res.errors.count + res.warnings.count) 项待处理", tint: .systemRed)
        } else if !res.warnings.isEmpty {
            qaBadge.update(text: "\(res.warnings.count) 项待处理", tint: .systemOrange)
        }
    }

}
