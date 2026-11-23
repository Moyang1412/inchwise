import AppKit
import Foundation

extension AppDelegate {
    /// 复盘's list rows break a two-line title near its middle. Keyed to the title's own frame, each rewrap shrank the
    /// frame and asked for another pass — a layout loop AppKit ends by raising, which crashed the app. Rows with long
    /// titles, resized through a range of widths, must settle: the same text on a second pass, nothing left dirty.
    @MainActor
    static func checkTitleWrapLayoutSettles() -> String? {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("title-wrap-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceStore(rootOverride: root)
        guard case .success(let account) = store.createAccount(brand: "折行测试", platform: "B站", displayName: "折行测试") else {
            return "title-wrap: account fixture failed"
        }
        let titles = ["地铁换乘为什么总要走很远", "菜市场的摊位为什么这样排", "为什么同一杯茶喝起来不一样",
                      "一个关于城市骑行路线怎么选的超长标题，看看三行会不会被截断", "Why the subway transfer is always so long"]
        let works = titles.enumerated().map { index, title in
            FollowerWork(id: "BVwrap\(index)", title: title, url: nil, publishedAt: Date().addingTimeInterval(Double(-index) * 3600),
                         views: 1_000 + index, likes: nil, comments: nil)
        }
        do { _ = try store.recordFollowerWorks(accountID: account.id, platform: "B站", works: works) } catch {
            return "title-wrap: works fixture failed (\(error))"
        }
        let rows = store.publishedWorks(accountID: account.id).map {
            PublishedWorkRow(work: $0, showsAccount: true, store: store, compact: true, showsTime: true, titleLines: 2, showsAvatar: false)
        }
        guard rows.count == titles.count else { return "title-wrap: expected \(titles.count) rows, got \(rows.count)" }
        // Both ways a list can hold rows: stretched to the column, and as wide as their content (where a rewrap
        // moves the row's own width — the case that looped in the app).
        let stretched = NSStackView(views: Array(rows.prefix(3)))
        stretched.orientation = .vertical
        stretched.alignment = .width
        let hugging = NSStackView(views: Array(rows.dropFirst(3)))
        hugging.orientation = .vertical
        hugging.alignment = .leading
        let list = NSStackView(views: [stretched, hugging])
        list.orientation = .vertical
        list.alignment = .leading
        stretched.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        hugging.widthAnchor.constraint(lessThanOrEqualTo: list.widthAnchor).isActive = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 600), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = list
        window.orderBack(nil)
        func titlesNow() -> [String] {
            rows.map { row in
                @MainActor func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
                return fields(row).first { $0.maximumNumberOfLines == 2 }?.stringValue ?? ""
            }
        }
        for width in stride(from: 220, through: 620, by: 23) {
            window.setContentSize(NSSize(width: CGFloat(width), height: 600))
            window.layoutIfNeeded()
            let first = titlesNow()
            window.layoutIfNeeded()
            guard titlesNow() == first, !rows.contains(where: \.needsLayout) else {
                return "title-wrap: rows did not settle at width \(width) (\(first) → \(titlesNow()))"
            }
        }
        guard let first = store.publishedWorks(accountID: account.id).first else { return "title-wrap: no work for the zero-width row" }
        let fresh = PublishedWorkRow(work: first, showsAccount: true, store: store, compact: true, showsTime: true, titleLines: 2, showsAvatar: false)
        if let failure = checkTitleWrapSurvivesZeroWidth(fresh, in: window) { return failure }
        print("title-wrap: PASS (long titles settle across widths and through a zero-width column, no layout loop)")
        return nil
    }

    /// A row whose text column is squeezed to nothing after it has wrapped once must stop asking for layout while it
    /// stays squeezed (nothing to wrap at zero width — asking again every pass is the same loop), then wrap again once
    /// it has room.
    @MainActor
    private static func checkTitleWrapSurvivesZeroWidth(_ row: NSView, in window: NSWindow) -> String? {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        window.contentView = host
        row.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(row)
        let width = row.widthAnchor.constraint(equalToConstant: 320)
        NSLayoutConstraint.activate([width, row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                                     row.topAnchor.constraint(equalTo: host.topAnchor)])
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        width.constant = 0
        for _ in 0..<4 { window.layoutIfNeeded() }
        guard !row.needsLayout else { return "title-wrap: a row squeezed to zero width keeps asking for layout" }
        width.constant = 320
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        guard !row.needsLayout else { return "title-wrap: a row restored from zero width did not settle" }
        return nil
    }
}
