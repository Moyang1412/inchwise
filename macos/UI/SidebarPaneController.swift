import AppKit
import Foundation

// MARK: - Sidebar Pane

final class SidebarPaneController: NSViewController {
    private let store: WorkspaceStore
    var onSelectMode: ((WorkspaceMode) -> Void)?

    private var navButtons: [WorkspaceMode: SidebarNavButton] = [:]

    init(store: WorkspaceStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSVisualEffectView()
        root.material = .sidebar
        root.blendingMode = .withinWindow
        root.state = .followsWindowActiveState

        let brand = BrandMarkView(frame: NSRect(x: 0, y: 0, width: 34, height: 34))
        brand.widthAnchor.constraint(equalToConstant: 34).isActive = true
        brand.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let appTitle = PanelUI.makeSectionTitle("CutLoom", size: 15)
        let appSub = PanelUI.makeCaption("织帧 · 视频创作台", size: 10.5)
        let titleCol = NSStackView(views: [appTitle, appSub])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 1

        let header = NSStackView(views: [brand, titleCol])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 9
        header.translatesAutoresizingMaskIntoConstraints = false

        let navStack = NSStackView()
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = ThemeTokens.Spacing.xs
        navStack.translatesAutoresizingMaskIntoConstraints = false

        let navigation: [WorkspaceMode] = [.inbox, .studio, .review, .schedule, .insights, .accounts]
        for mode in navigation {
            let btn = SidebarNavButton(title: "  \(mode.title)", target: self, action: #selector(navTapped(_:)))
            btn.image = NSImage(systemSymbolName: mode.symbolName, accessibilityDescription: mode.title)
            btn.tag = mode.rawValue
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 34).isActive = true
            navButtons[mode] = btn
            navStack.addArrangedSubview(btn)
            if mode == .insights { navStack.setCustomSpacing(14, after: btn) }
            btn.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
        }

        root.addSubview(header)
        root.addSubview(navStack)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),

            navStack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            navStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            navStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

        ])
        view = root
    }

    func reload(activeMode: WorkspaceMode) {
        let inboxCount = store.listInboxProposals().count
        let blockerCount = store.items.reduce(0) { $0 + $1.reviewNotes.filter { !$0.resolved }.count + $1.unresolvedCount }

        for (mode, btn) in navButtons {
            btn.state = (mode == activeMode) ? .on : .off
            switch mode {
            case .inbox: btn.badgeCount = inboxCount
            case .review: btn.badgeCount = blockerCount
            default: btn.badgeCount = 0
            }
        }
    }

    @objc private func navTapped(_ sender: NSButton) {
        guard let mode = WorkspaceMode(rawValue: sender.tag) else { return }
        onSelectMode?(mode)
    }

}

