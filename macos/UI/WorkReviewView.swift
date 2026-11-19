import AppKit
import AVKit

/// 复盘: pick a published video on the left; on the right, its numbers, the local cut playing in place, and two notes —
/// 哪里不足 / 下次怎么改. Notes save as you type.
final class WorkReviewView: NSView {
    static let listWidth: CGFloat = 300
    private static let selectionKey = "CutLoom.workReview.selected"
    private static let filterKey = "CutLoom.workReview.filter"

    var onOpenAccounts: (() -> Void)?

    let store: WorkspaceStore
    let defaults: UserDefaults
    private(set) var works: [PublishedWork] = []
    var listRows: [PublishedWorkRow] = []
    var selectedWorkID: String? {
        didSet { if selectedWorkID != oldValue { defaults.set(selectedWorkID, forKey: Self.selectionKey) } }
    }

    private let listTitle = PanelUI.makeSectionTitle("复盘", size: 22)
    private let listMeta = PanelUI.makeInlineCaption("", size: 12, horizontalCompression: .defaultLow)
    private lazy var filterControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: ["全部", "还没复盘"], trackingMode: .selectOne, target: self, action: #selector(filterChanged))
        control.controlSize = .small
        control.selectedSegment = defaults.integer(forKey: Self.filterKey) == 1 ? 1 : 0
        control.setAccessibilityLabel("复盘筛选")
        return control
    }()
    private let brandPopup = NSPopUpButton()
    private let listStack: NSStackView
    private let listScroll: NSScrollView
    private let listEmpty = NSStackView()

    let detailScroll: NSScrollView
    let detailStack: NSStackView
    let titleLabel = NSTextField(wrappingLabelWithString: "")
    let metaRow = NSStackView()
    let metricsRow = NSStackView()
    lazy var stage = WorkVideoStage(owner: self)
    let shortcomingsEditor = WorkNoteEditor(title: "哪里不足", placeholder: "节奏、开头、画面、信息量……写下这条最可惜的地方")
    let improvementsEditor = WorkNoteEditor(title: "下次怎么改", placeholder: "下一条具体要换的做法，越具体越好")
    let savedLabel = PanelUI.makeInlineCaption("", size: 11)
    var saveTimer: DispatchSourceTimer?
    var loadedNoteWorkID: String?
    private let detailEmpty = NSView()

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        (listScroll, listStack) = PanelUI.makeScrollStack(spacing: 2, insets: NSEdgeInsets(top: 4, left: 10, bottom: 12, right: 10))
        (detailScroll, detailStack) = PanelUI.makeScrollStack(spacing: 14, insets: NSEdgeInsets(top: 20, left: 24, bottom: 24, right: 24), maximumWidth: 860)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("work-review")
        selectedWorkID = defaults.string(forKey: Self.selectionKey)
        buildList()
        buildDetail()
        NotificationCenter.default.addObserver(self, selector: #selector(mediaChanged), name: .accountAvatarsDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { NotificationCenter.default.removeObserver(self) }

    private func buildList() {
        brandPopup.controlSize = .small
        brandPopup.target = self
        brandPopup.action = #selector(filterChanged)
        brandPopup.setAccessibilityLabel("按账号筛选")
        let titleRow = NSStackView(views: [listTitle, NSView()])
        let filters = NSStackView(views: [filterControl, NSView(), brandPopup])
        filters.alignment = .centerY
        let header = NSStackView(views: [titleRow, listMeta, filters])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 6
        header.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 8, right: 14)
        [titleRow, filters].forEach { $0.widthAnchor.constraint(equalTo: header.widthAnchor, constant: -32).isActive = true }

        let column = NSView()
        let hairline = ThemedLayerView()
        hairline.dynamicBackgroundProvider = { ThemeTokens.hairlineBorder }
        [header, listScroll, hairline, column].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        [header, listScroll].forEach(column.addSubview)
        addSubview(column)
        addSubview(hairline)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.widthAnchor.constraint(equalToConstant: Self.listWidth),
            header.topAnchor.constraint(equalTo: column.topAnchor),
            header.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            listScroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            listScroll.bottomAnchor.constraint(equalTo: column.bottomAnchor),
            hairline.leadingAnchor.constraint(equalTo: column.trailingAnchor),
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.widthAnchor.constraint(equalToConstant: 0.5),
        ])

        listEmpty.orientation = .vertical
        listEmpty.alignment = .leading
        listEmpty.spacing = 8
        listEmpty.edgeInsets = NSEdgeInsets(top: 12, left: 8, bottom: 0, right: 8)

        detailScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detailScroll)
        NSLayoutConstraint.activate([
            detailScroll.topAnchor.constraint(equalTo: topAnchor),
            detailScroll.leadingAnchor.constraint(equalTo: hairline.trailingAnchor),
            detailScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: Data

    private var filteredWorks: [PublishedWork] {
        var list = store.allPublishedWorks()
        if brandPopup.indexOfSelectedItem > 0, let brand = brandPopup.titleOfSelectedItem { list = list.filter { $0.brand == brand } }
        if filterControl.selectedSegment == 1 { list = list.filter { !$0.hasReview } }
        return list
    }

    func reload() {
        let all = store.allPublishedWorks()
        let brands = Array(Set(all.map(\.brand))).sorted()
        let chosen = brandPopup.indexOfSelectedItem > 0 ? brandPopup.titleOfSelectedItem : nil
        brandPopup.removeAllItems()
        brandPopup.addItems(withTitles: ["全部账号"] + brands)
        if let chosen, brands.contains(chosen) { brandPopup.selectItem(withTitle: chosen) } else { brandPopup.selectItem(at: 0) }
        brandPopup.isHidden = brands.count < 2

        let reviewed = all.filter(\.hasReview).count
        listMeta.stringValue = all.isEmpty ? "还没有已发布的作品" : "\(all.count) 条已发布 · \(reviewed) 条写过复盘"
        works = filteredWorks
        if selectedWorkID.flatMap(store.publishedWork(id:)) == nil { selectedWorkID = works.first?.id }
        renderList()
        renderDetail()
    }

    private func renderList() {
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        listRows.removeAll()
        listEmpty.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !works.isEmpty else {
            let all = store.allPublishedWorks()
            let text = all.isEmpty ? "连接账号、取一次作品后，发过的视频会列在这里。" : "这个筛选下没有作品。"
            listEmpty.addArrangedSubview(PanelUI.makeCaption(text, size: 12))
            if all.isEmpty {
                listEmpty.addArrangedSubview(PanelUI.makeActionButton("去账号连接平台", target: self, action: #selector(openAccountsTapped), prominent: true))
            }
            PanelUI.addFullWidthRow(listEmpty, to: listStack)
            return
        }
        for work in works {
            let row = PublishedWorkRow(work: work, showsAccount: true, store: store, compact: true)
            row.isSelectedRow = work.id == selectedWorkID
            row.onActivate = { [weak self] in self?.select(workID: work.id) }
            listRows.append(row)
            PanelUI.addFullWidthRow(row, to: listStack)
        }
    }

    func select(workID: String) {
        guard store.publishedWork(id: workID) != nil else { return }
        commitNotes()
        selectedWorkID = workID
        if !works.contains(where: { $0.id == workID }) {
            filterControl.selectedSegment = 0
            brandPopup.selectItem(at: 0)
            works = filteredWorks
            renderList()
        }
        listRows.forEach { $0.isSelectedRow = $0.work.id == workID }
        renderDetail()
        if let row = listRows.first(where: { $0.work.id == workID }) { row.scrollToVisible(row.bounds) }
    }

    @objc private func filterChanged() {
        defaults.set(filterControl.selectedSegment, forKey: Self.filterKey)
        works = filteredWorks
        renderList()
    }

    @objc private func openAccountsTapped() { onOpenAccounts?() }

    @objc private func mediaChanged() {
        guard !isHidden, window != nil else { return }
        listRows.forEach { $0.needsDisplay = true }
        reload()
    }

    var detailEmptyView: NSView { detailEmpty }
}
