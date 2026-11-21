import AppKit
import Foundation

// MARK: - Main 4-Pane NSSplitViewController

final class MainSplitViewController: NSSplitViewController {
    enum UnsavedDecision { case retry, discard, cancel }
    var decideUnsavedEdits: ((String) -> UnsavedDecision)?
    var awaitingEditDecision = false
    var startupDrafts: [DraftBuffer] = []
    var draftBannerText: String? { detailController.draftBannerText }
    let store: WorkspaceStore
    private let persistLayout: Bool
    let layoutDefaults: UserDefaults
    var activeMode: WorkspaceMode = .inbox
    var pickingManualReviewItem = false
    var writingFocus: WritingFocusState?
    private var isRestoringLayout = false
    private var reloadedAtNotice = -1
    let sidebarController: SidebarPaneController
    let listController: ContentListPaneController
    let detailController: WorkspaceDetailController
    let inspectorView: InspectorPanelView
    private(set) var sidebarItem: NSSplitViewItem!
    private(set) var listItem: NSSplitViewItem!
    private(set) var detailItem: NSSplitViewItem!
    private(set) var inspectorItem: NSSplitViewItem!
    private let paletteController = CommandPaletteController()
    private var integrationWindow: IntegrationToolsWindow?
    let deletionUndoManager = UndoManager()
    private static let sidebarMinimumWidth: CGFloat = 180, sidebarMaximumWidth: CGFloat = 220, sidebarDefaultWidth: CGFloat = 200

    enum LayoutKey {
        static let sidebarCollapsed = "CutLoom.layout.sidebarCollapsed"
        static let inspectorCollapsed = "CutLoom.layout.inspectorCollapsed"
        static let sidebarWidth = "CutLoom.layout.sidebarWidth"
        static let listWidth = "CutLoom.layout.listWidth"
        static let inspectorWidth = "CutLoom.layout.inspectorWidth"
        static let activeMode = "CutLoom.layout.activeMode"
        static let lastStartupDay = "CutLoom.layout.lastStartupDay"
        static let selection = "CutLoom.layout.selection"
        static let coverGrid = "CutLoom.layout.coverGrid"
    }

    init(store: WorkspaceStore, persistLayout: Bool = true, layoutDefaults: UserDefaults = .standard) {
        self.store = store
        self.persistLayout = persistLayout
        self.layoutDefaults = layoutDefaults
        self.sidebarController = SidebarPaneController(store: store)
        self.listController = ContentListPaneController(store: store)
        self.detailController = WorkspaceDetailController(store: store, defaults: layoutDefaults, tracksOnboardingCompletion: persistLayout)
        self.inspectorView = InspectorPanelView(store: store)
        super.init(nibName: nil, bundle: nil)
        if persistLayout { listController.restoreDisplayMode(isGrid: layoutDefaults.bool(forKey: LayoutKey.coverGrid)) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()

        let inspectorVC = NSViewController()
        inspectorVC.view = inspectorView

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarController)
        sidebarItem.minimumThickness = Self.sidebarMinimumWidth
        sidebarItem.maximumThickness = Self.sidebarMaximumWidth
        sidebarItem.canCollapse = true
        sidebarItem.collapseBehavior = .useConstraints
        sidebarItem.allowsFullHeightLayout = true
        sidebarItem.titlebarSeparatorStyle = .none

        listItem = NSSplitViewItem(contentListWithViewController: listController)
        listItem.minimumThickness = 264
        listItem.maximumThickness = 340
        listItem.canCollapse = true
        listItem.collapseBehavior = .useConstraints
        listItem.isCollapsed = true

        detailItem = NSSplitViewItem(viewController: detailController)
        detailItem.minimumThickness = 440
        detailItem.holdingPriority = .defaultLow

        inspectorItem = NSSplitViewItem(viewController: inspectorVC)
        inspectorItem.minimumThickness = 240
        inspectorItem.maximumThickness = 310
        inspectorItem.canCollapse = true
        inspectorItem.collapseBehavior = .useConstraints
        inspectorItem.isCollapsed = true

        addSplitViewItem(sidebarItem)
        addSplitViewItem(listItem)
        addSplitViewItem(detailItem)
        addSplitViewItem(inspectorItem)

        if persistLayout {
            restoreLayoutState()
        }

        wireCallbacks()
        startupDrafts = store.pendingDraftBuffers().filter { draft in
            if let (itemID, path) = scriptField(for: draft.key),
               store.items.first(where: { $0.id == itemID })?[keyPath: path] == draft.text {
                store.clearDraftBuffer(key: draft.key)
                return false
            }
            return true
        }
        // A burst of notices, or one already redrawn for (a page's onMutated), reloads once.
        store.onChange = { [weak self] in if let self, self.store.notifyCount != self.reloadedAtNotice { self.reloadAll() } }
        store.startInboxWatcher()
        if persistLayout {
            if let saved = layoutDefaults.string(forKey: LayoutKey.selection), store.items.contains(where: { $0.id == saved }) {
                store.selectedID = saved
            }
            let recovering = store.statusMessage.hasPrefix("检测到状态损坏，已从最近备份恢复")
            let mode = startupWorkspaceMode()
            showMode(recovering ? .inbox : mode, restoringLayout: true)
            if recovering { detailController.showStartupRecovery(store.statusMessage) }
        } else {
            reloadAll()
        }
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        guard persistLayout, !isRestoringLayout, view.window != nil else { return }
        saveLayoutState()
    }

    func restoreLayoutState() {
        guard isViewLoaded else { return }
        isRestoringLayout = true
        defer { isRestoringLayout = false }
        if layoutDefaults.object(forKey: LayoutKey.sidebarCollapsed) != nil {
            sidebarItem.isCollapsed = layoutDefaults.bool(forKey: LayoutKey.sidebarCollapsed)
        }
        if layoutDefaults.object(forKey: LayoutKey.inspectorCollapsed) != nil {
            inspectorItem.isCollapsed = layoutDefaults.bool(forKey: LayoutKey.inspectorCollapsed)
        }
        let targetSidebarW = preferredSidebarWidth
        if !sidebarItem.isCollapsed {
            splitView.setPosition(targetSidebarW, ofDividerAt: 0)
        }
        let savedListW = layoutDefaults.double(forKey: LayoutKey.listWidth)
        let targetListW = savedListW >= 264 ? min(340, savedListW) : 272
        if !listItem.isCollapsed {
            let leftOffset = sidebarItem.isCollapsed ? 0 : targetSidebarW
            splitView.setPosition(leftOffset + CGFloat(targetListW), ofDividerAt: 1)
        }
    }

    var preferredSidebarWidth: CGFloat {
        let savedWidth = CGFloat(layoutDefaults.double(forKey: LayoutKey.sidebarWidth))
        guard persistLayout, savedWidth > 0 else { return Self.sidebarDefaultWidth }
        return max(Self.sidebarMinimumWidth, min(Self.sidebarMaximumWidth, savedWidth))
    }

    private func wireCallbacks() {
        sidebarController.onSelectMode = { [weak self] mode in self?.switchMode(mode) }
        detailController.onRestoreDrafts = { [weak self] in self?.restoreStartupDrafts() }
        detailController.onDiscardDrafts = { [weak self] in self?.confirmDiscardDrafts() }
        detailController.beforeCreatingFollowUp = { [weak self] action in self?.afterSavingEdits(action) }
        listController.beforeSelectionMutation = { [weak self] action in self?.afterSavingEdits(action) }
        inspectorView.beforeSelectionMutation = { [weak self] action in self?.afterSavingEdits(action) }

        listController.onSelectionChanged = { [weak self] id in
            guard let self else { return }
            self.selectItem(id)
        }
        listController.onOpenMode = { [weak self] id, mode in
            guard let self else { return }
            self.switchMode(mode, itemID: id, showPostReviewDetail: mode == .insights) {
                if mode == .studio { self.detailController.focusScript() }
            }
        }
        listController.onDelete = { [weak self] id in self?.deleteContent(id: id) }
        listController.onDisplayModeChanged = { [weak self] isGrid in
            guard let self, self.persistLayout else { return }
            self.layoutDefaults.set(isGrid, forKey: LayoutKey.coverGrid)
        }
        listController.onMutated = { [weak self] in self?.reloadAll() }
        listController.onSearchChanged = { [weak self] in self?.listItem.isCollapsed = false }

        detailController.onJumpItemAndMode = { [weak self] id, mode in
            guard let self else { return }
            self.switchMode(mode, itemID: id, showPostReviewDetail: mode == .insights)
        }
        detailController.onSelectMode = { [weak self] mode in
            self?.switchMode(mode)
        }
        detailController.onSelectFollowerPlatform = { [weak self] platform in
            self?.switchMode(.accounts) { self?.detailController.focusFollowerPlatform(platform) }
        }
        wirePipelineCallbacks()
        wireAccountDeletion()
        detailController.onBrowseReviewItems = { [weak self] in
            guard let self else { return }
            self.switchMode(.insights, showPostReviewDetail: true, browseReviewItems: true) { self.listController.focusSearch() }
        }
        detailController.onPickManualReviewItem = { [weak self] in
            guard let self else { return }
            self.switchMode(.insights, showPostReviewDetail: true, browseReviewItems: true) {
                self.pickingManualReviewItem = true
                self.store.statusMessage = "请从列表选择要补录数据的作品"
                self.reloadAll()
                self.listController.focusSearch()
            }
        }
        detailController.onBindReviewRelease = { [weak self] in self?.inspectorView.bindReleaseTapped() }
        detailController.onNewIdea = { [weak self] in self?.createNewIdea() }
        detailController.onQuickCapture = { [weak self] in self?.presentQuickCaptureSheet() }
        detailController.onScanDirectory = { [weak self] in self?.openScanDirectorySheet() }
        detailController.onPickOrCreateItem = { [weak self] in
            guard let self else { return }
            if let first = self.store.items.first {
                self.selectItem(first.id)
            } else {
                self.createNewIdea()
            }
        }
        detailController.onMutated = { [weak self] in self?.reloadAll() }
        inspectorView.onMutated = { [weak self] in self?.reloadAll() }
    }

    func backupWorkspace() {
        afterSavingEdits { [self] in store.backupNow(); reloadAll() }
    }

    func confirmWorkspaceRestore() {
        let alert = NSAlert()
        guard let backup = store.latestBackup() else {
            alert.messageText = "没有可用的整库备份"
            alert.informativeText = "可通过「文件 → 创建整库备份」保存当前工作台。"
            alert.runModal()
            return
        }
        alert.alertStyle = .warning
        alert.messageText = "恢复整库工作台状态？"
        let date = (try? backup.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let time = date.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .medium) } ?? "时间未知"
        alert.informativeText = "备份：\(time)。选题、账号数据、排期与复盘记录等会一起回退；这不是单条撤销，不会恢复外部素材文件。保存恢复结果前，应用会备份磁盘上的当前状态。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "恢复整库").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        afterSavingEdits { [self] in
            let result = store.restoreBackup(at: backup)
            reloadAll()
            let feedback = NSAlert()
            feedback.messageText = result
            feedback.runModal()
        }
    }

    func setSidebarCollapsed(_ collapsed: Bool) {
        sidebarItem.isCollapsed = collapsed
        if persistLayout { saveLayoutState() }
    }

    func setInspectorCollapsed(_ collapsed: Bool) {
        let revealedInspector = !collapsed && inspectorItem.isCollapsed
        let listWasCollapsed = listItem.isCollapsed
        if !collapsed {
            let windowW = view.window?.frame.width ?? view.bounds.width
            if windowW > 0, windowW < 1280, !listItem.isCollapsed {
                listItem.isCollapsed = true
            }
        }
        inspectorItem.isCollapsed = collapsed
        if collapsed, AppFeatures.showsLegacyCreation,
           activeMode != .inbox && activeMode != .accounts && activeMode != .insights && listItem.isCollapsed {
            listItem.isCollapsed = false
        }
        if revealedInspector { inspectorView.reload() }
        if listWasCollapsed && !listItem.isCollapsed { listController.refreshForStoreChanges() }
        if persistLayout { saveLayoutState() }
    }

    func reloadAll() {
        reloadedAtNotice = store.notifyCount
        // Cheap for the observer (revision compare): keeps the menu-bar count in step with in-app changes.
        defer { NotificationCenter.default.post(name: FollowerStatusItemController.storeDidChange, object: nil) }
        if persistLayout {
            layoutDefaults.set(activeMode.rawValue, forKey: LayoutKey.activeMode)
            layoutDefaults.set(store.selectedID, forKey: LayoutKey.selection)
        }
        if store.errorMessage?.contains("另一个窗口改了同一条内容，你的修改已留作草稿") == true {
            startupDrafts = store.pendingDraftBuffers()
        }
        if !sidebarItem.isCollapsed { sidebarController.reload(activeMode: activeMode) }
        if !listItem.isCollapsed { listController.refreshForStoreChanges() }
        detailController.setDraftCount(startupDrafts.filter(isRecoverableDraft).count)
        detailController.reload(mode: activeMode)
        if !inspectorItem.isCollapsed { inspectorView.reload() }
        if let window = view.window { updateWindowChrome(window) }
    }

    func deleteContent(id: String) {
        afterSavingEdits { [self] in
            guard let tombstone = store.deleteItemForUndo(id: id) else { return }
            registerRestore(tombstone)
            reloadAll()
        }
    }

    private func registerRestore(_ tombstone: DeletedItemTombstone) {
        deletionUndoManager.registerUndo(withTarget: self) { controller in
            guard controller.store.restoreDeletedItem(tombstone) else { return }
            controller.deletionUndoManager.registerUndo(withTarget: controller) { controller in
                guard let updated = controller.store.deleteItemForUndo(id: tombstone.id) else { return }
                controller.registerRestore(updated)
                controller.reloadAll()
            }
            controller.reloadAll()
        }
        deletionUndoManager.setActionName("删除条目")
    }

    @objc func createNewIdea() {
        afterSavingEdits { [self] in
            store.createItem(title: "新视频选题 \(store.items.count + 1)")
            showMode(.studio)
        }
    }

    @objc func focusSearchField() {
        exitWritingFocus()
        guard AppFeatures.showsLegacyCreation else { return }
        if listItem.isCollapsed {
            listItem.isCollapsed = false
            listController.refreshForStoreChanges()
        }
        listController.focusSearch()
    }

    @objc func commitCurrentEdits() {
        flushAllPendingEdits()
        reloadAll()
    }

    @objc func selectRelativeItem(delta: Int) {
        let items = store.items
        guard !items.isEmpty else { return }
        let curIdx = store.selectedID.flatMap { id in items.firstIndex(where: { $0.id == id }) } ?? 0
        let nextIdx = max(0, min(items.count - 1, curIdx + delta))
        selectItem(items[nextIdx].id)
    }

    @objc func openTeleprompterForCurrentItem() {
        guard flushAllPendingEdits() else { return }
        guard let item = store.selectedItem else { return }
        TeleprompterWindowController.shared.present(
            title: item.title,
            script: item.body,
            coreHook: item.coreHook,
            wpm: item.wordsPerMinute
        )
    }

    @objc func optimizeHookForCurrentItem() {
        guard flushAllPendingEdits() else { return }
        store.generateHookVariant(preferRemote: true)
        reloadAll()
    }

    @objc func toggleSidebarPane() {
        if writingFocus != nil { exitWritingFocus(); return }
        let revealing = sidebarItem.isCollapsed
        sidebarItem.animator().isCollapsed = !revealing
        if revealing { sidebarController.reload(activeMode: activeMode) }
        if persistLayout { saveLayoutState() }
    }

    @objc func toggleListPane() {
        if writingFocus != nil { exitWritingFocus(); return }
        guard AppFeatures.showsLegacyCreation else { return }
        let revealing = listItem.isCollapsed
        listItem.animator().isCollapsed = !revealing
        if revealing { listController.refreshForStoreChanges() }
        if persistLayout { saveLayoutState() }
    }

    @objc func toggleInspectorPane() {
        if writingFocus != nil { exitWritingFocus(); return }
        let revealing = inspectorItem.isCollapsed
        inspectorItem.animator().isCollapsed = !revealing
        if revealing { inspectorView.reload() }
        if persistLayout { saveLayoutState() }
    }

    @objc func showCommandPalette() {
        var actions: [PaletteAction] = AppFeatures.visibleModes.enumerated().map { offset, mode in
            PaletteAction(title: "切换到「\(mode.title)」工作区", subtitle: mode.subtitle, shortcut: "⌘\(offset + 1)") { [weak self] in
                self?.switchMode(mode)
            }
        }
        actions.append(PaletteAction(title: "快速记一笔", subtitle: "新建选题并记录受众误区与钩子", shortcut: "⇧⌘N") { [weak self] in
            self?.presentQuickCaptureSheet()
        })
        actions.append(PaletteAction(title: "AI 与数据工具", subtitle: "DeepSeek 网页搜索、转写、识字、配音与 TikHub 作品查询", shortcut: "") { [weak self] in
            self?.presentIntegrationTools()
        })
        actions.append(PaletteAction(title: "TikHub 作品查询", subtitle: "从分享链接提取公开作品数据", shortcut: "") { [weak self] in
            self?.presentIntegrationTools(.postLookup)
        })
        actions.append(PaletteAction(title: "按当前风格与规则生成脚本 + 分镜", subtitle: "离线模板 + 风格卡与规则注入", shortcut: "") { [weak self] in
            self?.store.generateLocalDraft()
            self?.switchMode(.studio)
        })
        actions.append(PaletteAction(title: "显示 / 隐藏导航栏", subtitle: "折叠或展开左侧工作区导航", shortcut: "⌃⌘S") { [weak self] in
            self?.toggleSidebarPane()
        })
        actions.append(PaletteAction(title: "显示 / 隐藏内容列表栏", subtitle: "切换中间内容队列面板", shortcut: "⌘L") { [weak self] in
            self?.toggleListPane()
        })
        actions.append(PaletteAction(title: "显示 / 隐藏右侧检查器", subtitle: "编辑状态、标签、排期与导出", shortcut: "⌘I") { [weak self] in
            self?.toggleInspectorPane()
        })
        actions.append(PaletteAction(title: "扫描本地内容目录（支持隔离其他文件）", subtitle: "识别分镜/脚本/QA/字幕/封面素材", shortcut: "") { [weak self] in
            self?.openScanDirectorySheet()
        })
        for item in store.items.prefix(15) {
            actions.append(PaletteAction(title: "打开：\(item.title)", subtitle: "[\(PanelUI.statusPresentation(item.status).label)] \(item.platform ?? "未定平台")", shortcut: "") { [weak self] in
                self?.switchMode(.studio, itemID: item.id)
            })
        }
        paletteController.present(over: view.window, actions: actions)
    }

    func presentIntegrationSettings() {
        if let integrationWindow, integrationWindow.window?.isKeyWindow == true {
            integrationWindow.showSettings()
            return
        }
        guard let window = view.window else { return }
        window.makeKeyAndOrderFront(nil)
        IntegrationSettings.present(over: window, credentials: store.integrationCredentials)
    }

    func presentIntegrationTools(_ initial: IntegrationTool? = nil) {
        if integrationWindow == nil {
            integrationWindow = IntegrationToolsWindow(credentials: store.integrationCredentials, currentScript: { [weak self] in
                guard let self, self.flushAllPendingEdits() else { return nil }
                return self.store.selectedItem?.body
            }, saveReference: { [weak self] result in
                guard let self, self.flushAllPendingEdits() else { return false }
                let previous = self.store.selectedID
                self.store.createItem(title: result.title, body: result.text, sourceURL: result.sourceURL?.absoluteString,
                                      platform: result.platform, tags: ["创作参考"])
                return self.store.selectedID != previous && self.store.errorMessage == nil
            })
        }
        integrationWindow?.present(initial)
    }

    @objc func presentQuickCaptureSheet() {
        afterSavingEdits { [self] in showQuickCaptureSheet() }
    }

    private func showQuickCaptureSheet() {
        let alert = NSAlert()
        alert.messageText = "快速记一笔"
        alert.informativeText = "粘贴 B站 / YouTube / 抖音 / 小红书链接可一键解析标题与封面，或手动录入选题："

        let titleField = NSTextField(frame: NSRect(x: 0, y: 118, width: 410, height: 24))
        titleField.placeholderString = "选题标题（必填，或点击下方「解析链接」自动填充）"
        let urlField = NSTextField(frame: NSRect(x: 0, y: 84, width: 320, height: 24))
        urlField.placeholderString = "参考链接 / 对标视频 URL（可选）"
        let mythField = NSTextField(frame: NSRect(x: 0, y: 50, width: 410, height: 24))
        mythField.placeholderString = "受众典型误区（可选）"
        let hookField = NSTextField(frame: NSRect(x: 0, y: 16, width: 410, height: 24))
        hookField.placeholderString = "前 5 秒反常识钩子（可选）"
        let statusHint = NSTextField(labelWithString: "")
        statusHint.frame = NSRect(x: 0, y: -4, width: 410, height: 16)
        statusHint.font = ThemeTokens.Typography.caption
        statusHint.textColor = .secondaryLabelColor

        let helper = QuickCaptureParseHelper(urlField: urlField, titleField: titleField, hookField: hookField, statusHint: statusHint)
        let parseBtn = NSButton(title: "解析链接", target: helper, action: #selector(QuickCaptureParseHelper.parseTapped))
        parseBtn.bezelStyle = .rounded
        parseBtn.frame = NSRect(x: 328, y: 82, width: 82, height: 28)

        let box = NSView(frame: NSRect(x: 0, y: 0, width: 410, height: 148))
        [titleField, urlField, parseBtn, mythField, hookField, statusHint].forEach { box.addSubview($0) }
        alert.accessoryView = box
        alert.addButton(withTitle: "加入工作台")
        alert.addButton(withTitle: "取消")

        let ok = withExtendedLifetime(helper) { alert.runModal() == .alertFirstButtonReturn }
        if ok {
            let t = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let urlStr = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            store.createItem(
                title: t.isEmpty ? "新灵感" : t,
                body: "",
                kind: "video",
                audienceMyth: mythField.stringValue,
                coreHook: hookField.stringValue,
                sourceURL: urlStr.isEmpty ? nil : urlStr,
                platform: helper.detectedPlatform,
                tags: helper.detectedTags
            )
            if !urlStr.isEmpty, let newID = store.selectedID {
                store.syncRemoteCover(itemID: newID) { [weak self] _ in
                    self?.reloadAll()
                }
            }
            showMode(.studio)
        }
    }

    private func openScanDirectorySheet() {
        afterSavingEdits { [self] in showScanDirectorySheet() }
    }

    private func showScanDirectorySheet() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let dirURL = panel.url else { return }
        if VibeKnowledgeImporter.looksLikeEpisodeDirectory(dirURL) {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "检测到 VibeKnowledge 期目录「\(dirURL.lastPathComponent)」"
            alert.informativeText = "可直接提取 出片说明、多平台文案、4 尺寸封面与成片索引，或仅扫描原始文件目录。"
            alert.addButton(withTitle: "导入期目录与文案")
            alert.addButton(withTitle: "仅扫描原始文件")
            alert.addButton(withTitle: "取消")
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn {
                _ = store.importVibeKnowledgeEpisode(at: dirURL)
                reloadAll()
                showMode(.studio)
                return
            } else if resp == .alertThirdButtonReturn {
                return
            }
        }
        Task { @MainActor in
            let activity = PanelActivity.begin("扫描目录")
            let scanned = await store.scanContentDirectory(at: dirURL)
            PanelActivity.end(activity)
            guard let scan = scanned else { return }
            let reviewer = ContentImportReviewController(scan: scan)
            if let decisions = reviewer.run() {
                _ = store.confirmContentImport(decisions: decisions)
                reloadAll()
            }
        }
    }

}

private final class QuickCaptureParseHelper: NSObject {
    weak var urlField: NSTextField?
    weak var titleField: NSTextField?
    weak var hookField: NSTextField?
    weak var statusHint: NSTextField?
    var detectedPlatform: String?
    var detectedTags: [String] = []

    init(urlField: NSTextField, titleField: NSTextField, hookField: NSTextField, statusHint: NSTextField) {
        self.urlField = urlField
        self.titleField = titleField
        self.hookField = hookField
        self.statusHint = statusHint
    }

    @objc func parseTapped() {
        let raw = urlField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else {
            statusHint?.stringValue = "请先粘贴一个视频链接"
            return
        }
        statusHint?.stringValue = MediaToolchainService.shared.hasYTDLP ? "正在调用 yt-dlp 解析元数据…" : "正在读取网页信息…"
        MediaToolchainService.shared.extractURLMetadata(urlString: raw) { [weak self] meta in
            guard let self else { return }
            guard let meta else {
                self.statusHint?.stringValue = "未能自动提取元数据，可手动补充标题后加入。"
                return
            }
            if (self.titleField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty {
                self.titleField?.stringValue = meta.title
            }
            self.detectedPlatform = meta.platform
            self.detectedTags = meta.tags
            if (self.hookField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty,
               let up = meta.uploader {
                let dur = meta.durationSeconds.map { " · \($0)s" } ?? ""
                self.hookField?.stringValue = "参考对标：\(up)\(dur)"
            }
            let platText = meta.platform ?? "外部链接"
            let durText = meta.durationSeconds.map { "\($0)s" } ?? ""
            self.statusHint?.stringValue = "已解析 [\(platText)] \(durText)（确认后将自动下载封面）"
        }
    }
}

