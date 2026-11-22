import AppKit

/// 今天: the day's date and anything needing a look, every platform's followers, the week's insights and the
/// videos published lately.
final class InboxDashboardView: NSView {
    let store: WorkspaceStore
    var onSelectScheduleDay: ((Date) -> Void)?
    var onSelectFollowerPlatform: ((String) -> Void)?
    var onOpenWork: ((String) -> Void)?
    var onManageAccounts: (() -> Void)?
    var onMutated: (() -> Void)?
    /// "followers" | "tikhub" | "sidecar" | "pending" — where to go is the detail controller's call.
    var onHealthSignal: ((String) -> Void)?

    let followerDashboard: InboxFollowerDashboardView
    let insightsView = FollowerInsightsView()
    let healthBar = SystemHealthBar()
    private(set) lazy var recentWorks = RecentWorksSection(store: store)
    private let headerDate = PanelUI.makeInlineCaption("", size: 12)

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        followerDashboard = InboxFollowerDashboardView(store: store, defaults: defaults)
        super.init(frame: .zero)
        buildUI()
        NotificationCenter.default.addObserver(self, selector: #selector(calendarDayChanged), name: .NSCalendarDayChanged, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        let heading = NSTextField(labelWithString: "今天")
        heading.font = ThemeTokens.Typography.overviewTitle
        healthBar.onActivate = { [weak self] id in self?.onHealthSignal?(id) }
        healthBar.showsOnlyAttention = true
        let dateLine = NSStackView(views: [headerDate, healthBar])
        dateLine.alignment = .centerY
        dateLine.spacing = ThemeTokens.Spacing.lg
        let headingColumn = NSStackView(views: [heading, dateLine])
        headingColumn.orientation = .vertical
        headingColumn.alignment = .leading
        headingColumn.spacing = ThemeTokens.Spacing.xs

        let (bodyScroll, bodyStack) = PanelUI.makeScrollStack(spacing: ThemeTokens.Spacing.xl, insets: PanelUI.overviewInsets,
                                                             maximumWidth: PanelUI.overviewWidth)
        bodyStack.detachesHiddenViews = true
        PanelUI.addFullWidthRow(headingColumn, to: bodyStack)
        followerDashboard.onSelectPlatform = { [weak self] platform in self?.onSelectFollowerPlatform?(platform) }
        followerDashboard.onManageAccounts = { [weak self] in self?.onManageAccounts?() }
        followerDashboard.onOpenWork = { [weak self] id in self?.onOpenWork?(id) }
        PanelUI.addFullWidthRow(followerDashboard, to: bodyStack)
        PanelUI.addFullWidthRow(insightsView, to: bodyStack)
        recentWorks.onOpenWork = { [weak self] id in self?.onOpenWork?(id) }
        recentWorks.onOpenSchedule = { [weak self] in self?.onSelectScheduleDay?(Date()) }
        PanelUI.addFullWidthRow(recentWorks, to: bodyStack)
        PanelUI.pinFill(bodyScroll, inside: self)
    }

    func reload(now: Date = Date()) {
        headerDate.stringValue = Self.dateFormatter.string(from: now)
        followerDashboard.reload(endingOn: FollowerAPI.day(now))
        insightsView.update(store.followerInsights(days: 7, endingOn: FollowerAPI.day(now)))
        healthBar.update(store.systemHealth(now: now))
        recentWorks.reload(now: now)
    }

    @objc private func calendarDayChanged() {
        if window != nil && !isHidden { reload() }
    }
}
