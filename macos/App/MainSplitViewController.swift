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
        if persistLayout {
            let recovering = store.statusMessage.hasPrefix("检测到状态损坏，已从最近备份恢复")
            showMode(recovering ? .inbox : startupWorkspaceMode())
            let startupMessages = [recovering ? store.statusMessage : nil, store.dataLocationWarning].compactMap { $0 }
            if !startupMessages.isEmpty { detailController.showStartupRecovery(startupMessages.joined(separator: "\n\n")) }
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
        let restore = alert.addButton(withTitle: "恢复整库")
        restore.hasDestructiveAction = true
        restore.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            self.afterSavingEdits { [self] in
                let result = self.store.restoreBackup(at: backup)
                self.reloadAll()
                let feedback = NSAlert()
                feedback.messageText = result
                if let win = self.view.window { feedback.beginSheetModal(for: win) } else { feedback.runModal() }
            }
        }
        if let win = view.window { alert.beginSheetModal(for: win, completionHandler: finish) } else { finish(alert.runModal()) }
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
        paletteController.present(over: view.window, actions: buildPaletteActions())
    }

    func buildPaletteActions() -> [PaletteAction] {
        var actions: [PaletteAction] = WorkspaceMode.allCases.enumerated().map { offset, mode in
            PaletteAction(title: "切换到「\(mode.title)」", subtitle: mode.subtitle, shortcut: "⌘\(offset + 1)") { [weak self] in
                self?.switchMode(mode)
            }
        }
        actions.append(PaletteAction(title: "周报", subtitle: "查看本周涨粉、发布作品与下周重点", shortcut: "") { [weak self] in
            self?.detailController.showWeeklyReport()
        })
        actions.append(PaletteAction(title: "复盘规律", subtitle: "什么样的作品跑赢平常，以及观众在问什么", shortcut: "") { [weak self] in
            self?.detailController.showReviewPatterns()
        })
        actions.append(PaletteAction(title: "设置…", subtitle: "自动刷新、外观、API 密钥与数据备份", shortcut: "⌘,") {
            (NSApp.delegate as? AppDelegate)?.openSettings(tab: 0)
        })
        actions.append(PaletteAction(title: "创建整库备份", subtitle: "把当前账号、粉丝快照和复盘记录存一份备份", shortcut: "") { [weak self] in
            self?.backupWorkspace()
        })
        actions.append(PaletteAction(title: "AI 与数据工具", subtitle: "DeepSeek 网页搜索、转写、识字、配音与 TikHub 作品查询", shortcut: "") { [weak self] in
            self?.presentIntegrationTools()
        })
        actions.append(PaletteAction(title: "TikHub 作品查询", subtitle: "从分享链接提取公开作品数据", shortcut: "") { [weak self] in
            self?.presentIntegrationTools(.postLookup)
        })
        actions.append(PaletteAction(title: "显示 / 隐藏导航栏", subtitle: "折叠或展开左侧导航", shortcut: "⌃⌘S") { [weak self] in
            self?.toggleSidebarPane()
        })
        for account in store.accounts where account.enabled {
            let platform = PanelUI.displayPlatformName(account.platform)
            actions.append(PaletteAction(
                title: "账号：\(account.brand) · \(platform)",
                subtitle: account.displayName.isEmpty ? "在账号页查看趋势与作品" : account.displayName,
                shortcut: "账号"
            ) { [weak self] in
                self?.switchMode(.accounts) {
                    self?.store.selectedAccountID = account.id
                    self?.reloadAll()
                }
            })
        }
        for work in store.allPublishedWorks().prefix(200) {
            let platform = PanelUI.displayPlatformName(work.platform)
            let day = PublishedWorkFormat.day(work.publishedAt)
            actions.append(PaletteAction(
                title: work.title,
                subtitle: "复盘 · \(platform) · \(work.brand) · \(day)",
                shortcut: "复盘"
            ) { [weak self] in
                self?.switchMode(.insights) {
                    self?.detailController.openWorkReview(work.id)
                }
            })
        }
        for video in store.benchmarkVideos().prefix(100) {
            let title = video.title.isEmpty ? BenchmarkVideoListRow.fallbackTitle(for: video) : video.title
            let subtitle = ["对标", video.platform, video.author.isEmpty ? nil : video.author].compactMap { $0 }.joined(separator: " · ")
            actions.append(PaletteAction(
                title: title,
                subtitle: subtitle,
                shortcut: "对标"
            ) { [weak self] in
                self?.switchMode(.benchmarks) {
                    self?.detailController.openBenchmarkVideo(video.id)
                }
            })
        }
        return actions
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
