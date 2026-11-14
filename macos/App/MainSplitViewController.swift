import AppKit
import Foundation

// MARK: - Main 4-Pane NSSplitViewController

final class MainSplitViewController: NSSplitViewController, NSToolbarDelegate {
    private let store: WorkspaceStore
    private var activeMode: WorkspaceMode = .inbox

    private let sidebarController: SidebarPaneController
    private let listController: ContentListPaneController
    private let detailController: WorkspaceDetailController
    private let inspectorView: InspectorPanelView
    private var listItem: NSSplitViewItem!
    private var inspectorItem: NSSplitViewItem!
    private let paletteController = CommandPaletteController()

    init(store: WorkspaceStore) {
        self.store = store
        self.sidebarController = SidebarPaneController(store: store)
        self.listController = ContentListPaneController(store: store)
        self.detailController = WorkspaceDetailController(store: store)
        self.inspectorView = InspectorPanelView(store: store)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()

        let inspectorVC = NSViewController()
        inspectorVC.view = inspectorView

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarController)
        sidebarItem.minimumThickness = 185
        sidebarItem.maximumThickness = 220

        listItem = NSSplitViewItem(contentListWithViewController: listController)
        listItem.minimumThickness = 240
        listItem.maximumThickness = 320
        listItem.isCollapsed = (activeMode == .inbox || activeMode == .accounts)

        let detailItem = NSSplitViewItem(viewController: detailController)
        detailItem.minimumThickness = 600

        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspectorVC)
        inspectorItem.minimumThickness = 250
        inspectorItem.maximumThickness = 320
        inspectorItem.isCollapsed = true

        addSplitViewItem(sidebarItem)
        addSplitViewItem(listItem)
        addSplitViewItem(detailItem)
        addSplitViewItem(inspectorItem)

        wireCallbacks()
        store.onChange = { [weak self] in
            DispatchQueue.main.async { self?.reloadAll() }
        }
        store.startInboxWatcher()
        reloadAll()
    }

    private func wireCallbacks() {
        sidebarController.onSelectMode = { [weak self] mode in self?.switchMode(mode) }
        sidebarController.onCommandPalette = { [weak self] in self?.showCommandPalette() }
        sidebarController.onBackup = { [weak self] in self?.store.backupNow(); self?.reloadAll() }
        sidebarController.onRestore = { [weak self] in _ = self?.store.restoreLatestBackup(); self?.reloadAll() }

        listController.onSelectionChanged = { [weak self] id in
            guard let self else { return }
            self.flushAllPendingEdits()
            self.store.selectedID = id
            self.reloadAll()
        }
        listController.onOpenMode = { [weak self] id, mode in
            guard let self else { return }
            self.flushAllPendingEdits()
            self.store.selectedID = id
            self.switchMode(mode)
        }
        listController.onMutated = { [weak self] in self?.reloadAll() }
        listController.onNewIdea = { [weak self] in self?.createNewIdea() }
        listController.onQuickCapture = { [weak self] in self?.presentQuickCaptureSheet() }

        detailController.onJumpItemAndMode = { [weak self] id, mode in
            guard let self else { return }
            self.flushAllPendingEdits()
            self.store.selectedID = id
            self.switchMode(mode)
        }
        detailController.onSelectMode = { [weak self] mode in
            self?.switchMode(mode)
        }
        detailController.onNewIdea = { [weak self] in self?.createNewIdea() }
        detailController.onQuickCapture = { [weak self] in self?.presentQuickCaptureSheet() }
        detailController.onScanDirectory = { [weak self] in self?.openScanDirectorySheet() }
        detailController.onMutated = { [weak self] in self?.reloadAll() }
        inspectorView.onMutated = { [weak self] in self?.reloadAll() }
    }

    private func flushAllPendingEdits() {
        detailController.commitActiveEdits()
        inspectorView.commitPendingEdits()
    }

    func switchMode(_ mode: WorkspaceMode) {
        flushAllPendingEdits()
        activeMode = mode
        listItem.isCollapsed = (mode == .inbox || mode == .accounts)
        reloadAll()
    }

    func setInspectorCollapsed(_ collapsed: Bool) {
        inspectorItem.isCollapsed = collapsed
    }

    func reloadAll() {
        sidebarController.reload(activeMode: activeMode)
        listController.reload()
        detailController.reload(mode: activeMode)
        inspectorView.reload()
    }

    @objc func createNewIdea() {
        store.createItem(title: "新视频选题 \(store.items.count + 1)")
        switchMode(.studio)
    }

    @objc func focusSearchField() {
        if listItem.isCollapsed { listItem.isCollapsed = false }
        listController.focusSearch()
    }

    @objc func commitCurrentEdits() {
        flushAllPendingEdits()
        reloadAll()
    }

    @objc func selectRelativeItem(delta: Int) {
        let items = store.items
        guard !items.isEmpty else { return }
        flushAllPendingEdits()
        let curIdx = store.selectedID.flatMap { id in items.firstIndex(where: { $0.id == id }) } ?? 0
        let nextIdx = max(0, min(items.count - 1, curIdx + delta))
        store.selectedID = items[nextIdx].id
        reloadAll()
    }

    @objc func openTeleprompterForCurrentItem() {
        flushAllPendingEdits()
        guard let item = store.selectedItem else { return }
        TeleprompterWindowController.shared.present(
            title: item.title,
            script: item.body,
            coreHook: item.coreHook,
            wpm: item.wordsPerMinute
        )
    }

    @objc func optimizeHookForCurrentItem() {
        flushAllPendingEdits()
        store.generateHookVariant(preferRemote: true)
        reloadAll()
    }

    @objc func toggleListPane() {
        listItem.animator().isCollapsed = !listItem.isCollapsed
    }

    @objc func toggleInspectorPane() {
        inspectorItem.animator().isCollapsed = !inspectorItem.isCollapsed
    }

    @objc func showCommandPalette() {
        var actions: [PaletteAction] = WorkspaceMode.allCases.map { mode in
            PaletteAction(title: "切换到「\(mode.title)」工作区", subtitle: mode.subtitle, shortcut: "⌘\(mode.rawValue + 1)") { [weak self] in
                self?.switchMode(mode)
            }
        }
        actions.append(PaletteAction(title: "快速捕获灵感 / 对标参考链接", subtitle: "新建选题并记录受众误区与钩子", shortcut: "⇧⌘N") { [weak self] in
            self?.presentQuickCaptureSheet()
        })
        actions.append(PaletteAction(title: "按当前风格与规则生成脚本 + 分镜", subtitle: "离线模板 + 风格卡与规则注入", shortcut: "") { [weak self] in
            self?.store.generateLocalDraft()
            self?.switchMode(.studio)
        })
        actions.append(PaletteAction(title: "显示 / 隐藏内容列表栏", subtitle: "切换中间内容队列面板", shortcut: "") { [weak self] in
            self?.toggleListPane()
        })
        actions.append(PaletteAction(title: "显示 / 隐藏右侧检查器", subtitle: "编辑状态、标签、排期与导出", shortcut: "⌘I") { [weak self] in
            self?.toggleInspectorPane()
        })
        actions.append(PaletteAction(title: "扫描本地内容目录（支持隔离其他文件）", subtitle: "识别分镜/脚本/QA/字幕/封面素材", shortcut: "") { [weak self] in
            self?.openScanDirectorySheet()
        })
        actions.append(PaletteAction(title: "立即备份快照到 backups/", subtitle: "保留完整 Core Envelope 状态快照", shortcut: "") { [weak self] in
            self?.store.backupNow()
            self?.reloadAll()
        })
        for item in store.items.prefix(15) {
            actions.append(PaletteAction(title: "打开：\(item.title)", subtitle: "[\(PanelUI.statusPresentation(item.status).label)] \(item.platform ?? "未定平台")", shortcut: "") { [weak self] in
                self?.store.selectedID = item.id
                self?.switchMode(.studio)
            })
        }
        paletteController.present(over: view.window, actions: actions)
    }

    @objc func presentQuickCaptureSheet() {
        let alert = NSAlert()
        alert.messageText = "快速捕获视频灵感"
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
        statusHint.font = .systemFont(ofSize: 11)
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
            switchMode(.studio)
        }
    }

    private func openScanDirectorySheet() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let dirURL = panel.url else { return }
        Task { @MainActor in
            guard let scan = await store.scanContentDirectory(at: dirURL) else { return }
            let reviewer = ContentImportReviewController(scan: scan)
            if let decisions = reviewer.run() {
                _ = store.confirmContentImport(decisions: decisions)
                reloadAll()
            }
        }
    }

    // MARK: - NSToolbarDelegate

    func makeToolbar() -> NSToolbar {
        let tb = NSToolbar(identifier: "MediaWorkbenchToolbar")
        tb.delegate = self
        tb.displayMode = .iconAndLabel
        return tb
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("list"), .init("capture"), .init("palette"), .flexibleSpace, .init("inspector")]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier.rawValue {
        case "list":
            item.label = "内容列表"
            item.toolTip = "显示或隐藏中间内容队列栏"
            item.image = NSImage(systemSymbolName: "sidebar.leading", accessibilityDescription: "Content List")
            item.target = self
            item.action = #selector(toggleListPane)
        case "capture":
            item.label = "快速捕获"
            item.toolTip = "快速捕获视频灵感 (⇧⌘N)"
            item.image = NSImage(systemSymbolName: "plus.bubble", accessibilityDescription: "Quick Capture")
            item.target = self
            item.action = #selector(presentQuickCaptureSheet)
        case "palette":
            item.label = "命令面板"
            item.toolTip = "打开命令面板 (⌘K)"
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Command Palette")
            item.target = self
            item.action = #selector(showCommandPalette)
        case "inspector":
            item.label = "检查器"
            item.toolTip = "显示或隐藏右侧检查器 (⌘I)"
            item.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Inspector")
            item.target = self
            item.action = #selector(toggleInspectorPane)
        default:
            return nil
        }
        return item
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
            self.statusHint?.stringValue = "✅ 已解析 [\(platText)] \(durText)（确认后将自动下载封面）"
        }
    }
}

