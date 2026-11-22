import AppKit
import Foundation

// MARK: - Main window: sidebar + page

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
    private var isRestoringLayout = false
    private var reloadedAtNotice = -1
    let sidebarController: SidebarPaneController
    let detailController: WorkspaceDetailController
    private(set) var sidebarItem: NSSplitViewItem!
    private(set) var detailItem: NSSplitViewItem!
    private let paletteController = CommandPaletteController()
    private var integrationWindow: IntegrationToolsWindow?
    let deletionUndoManager = UndoManager()
    private static let sidebarMinimumWidth: CGFloat = 180, sidebarMaximumWidth: CGFloat = 220, sidebarDefaultWidth: CGFloat = 200

    enum LayoutKey {
        static let sidebarCollapsed = "CutLoom.layout.sidebarCollapsed"
        static let sidebarWidth = "CutLoom.layout.sidebarWidth"
        static let activeMode = "CutLoom.layout.activeMode"
        static let lastStartupDay = "CutLoom.layout.lastStartupDay"
    }

    init(store: WorkspaceStore, persistLayout: Bool = true, layoutDefaults: UserDefaults = .standard) {
        self.store = store
        self.persistLayout = persistLayout
        self.layoutDefaults = layoutDefaults
        self.sidebarController = SidebarPaneController(store: store)
        self.detailController = WorkspaceDetailController(store: store, defaults: layoutDefaults)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarController)
        sidebarItem.minimumThickness = Self.sidebarMinimumWidth
        sidebarItem.maximumThickness = Self.sidebarMaximumWidth
        sidebarItem.canCollapse = true
        sidebarItem.collapseBehavior = .useConstraints
        sidebarItem.allowsFullHeightLayout = true
        sidebarItem.titlebarSeparatorStyle = .none

        detailItem = NSSplitViewItem(viewController: detailController)
        detailItem.minimumThickness = 440
        detailItem.holdingPriority = .defaultLow

        addSplitViewItem(sidebarItem)
        addSplitViewItem(detailItem)

        if persistLayout { restoreLayoutState() }

        wireCallbacks()
        startupDrafts = store.pendingDraftBuffers()
        // A burst of notices, or one already redrawn for (a page's onMutated), reloads once.
        store.onChange = { [weak self] in if let self, self.store.notifyCount != self.reloadedAtNotice { self.reloadAll() } }
        store.startInboxWatcher()
        if persistLayout {
            let recovering = store.statusMessage.hasPrefix("检测到状态损坏，已从最近备份恢复")
            showMode(recovering ? .inbox : startupWorkspaceMode())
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
        if !sidebarItem.isCollapsed { splitView.setPosition(preferredSidebarWidth, ofDividerAt: 0) }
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
        detailController.onSelectMode = { [weak self] mode in self?.switchMode(mode) }
        detailController.onSelectFollowerPlatform = { [weak self] platform in
            self?.switchMode(.accounts) { self?.detailController.focusFollowerPlatform(platform) }
        }
        detailController.onSelectScheduleDay = { [weak self] day in
            self?.switchMode(.schedule) { self?.detailController.selectCalendarDay(day) }
        }
        wireAccountDeletion()
        detailController.onMutated = { [weak self] in self?.reloadAll() }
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
        alert.informativeText = "备份：\(time)。账号、粉丝数据、作品与复盘记录会一起回退；这不是单条撤销，不会恢复外部文件。保存恢复结果前，应用会备份磁盘上的当前状态。"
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

    func reloadAll() {
        reloadedAtNotice = store.notifyCount
        // Cheap for the observer (revision compare): keeps the menu-bar count in step with in-app changes.
        defer { NotificationCenter.default.post(name: FollowerStatusItemController.storeDidChange, object: nil) }
        if persistLayout { layoutDefaults.set(activeMode.rawValue, forKey: LayoutKey.activeMode) }
        if store.errorMessage?.contains("另一个窗口改了同一条内容，你的修改已留作草稿") == true {
            startupDrafts = store.pendingDraftBuffers()
        }
        if !sidebarItem.isCollapsed { sidebarController.reload(activeMode: activeMode) }
        detailController.setDraftCount(startupDrafts.filter(isRecoverableDraft).count)
        detailController.reload(mode: activeMode)
        if let window = view.window { updateWindowChrome(window) }
    }

    @objc func commitCurrentEdits() {
        flushAllPendingEdits()
        reloadAll()
    }

    @objc func toggleSidebarPane() {
        let revealing = sidebarItem.isCollapsed
        sidebarItem.animator().isCollapsed = !revealing
        if revealing { sidebarController.reload(activeMode: activeMode) }
        if persistLayout { saveLayoutState() }
    }

    @objc func showCommandPalette() {
        var actions: [PaletteAction] = WorkspaceMode.allCases.enumerated().map { offset, mode in
            PaletteAction(title: "切换到「\(mode.title)」", subtitle: mode.subtitle, shortcut: "⌘\(offset + 1)") { [weak self] in
                self?.switchMode(mode)
            }
        }
        actions.append(PaletteAction(title: "AI 与数据工具", subtitle: "DeepSeek 网页搜索、转写、识字、配音与 TikHub 作品查询", shortcut: "") { [weak self] in
            self?.presentIntegrationTools()
        })
        actions.append(PaletteAction(title: "TikHub 作品查询", subtitle: "从分享链接提取公开作品数据", shortcut: "") { [weak self] in
            self?.presentIntegrationTools(.postLookup)
        })
        actions.append(PaletteAction(title: "显示 / 隐藏导航栏", subtitle: "折叠或展开左侧导航", shortcut: "⌃⌘S") { [weak self] in
            self?.toggleSidebarPane()
        })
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
        if integrationWindow == nil { integrationWindow = IntegrationToolsWindow(credentials: store.integrationCredentials) }
        integrationWindow?.present(initial)
    }
}
