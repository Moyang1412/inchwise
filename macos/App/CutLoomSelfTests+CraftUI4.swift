import AppKit
import Foundation

extension AppDelegate {
    /// Craft round 4 (Claude): 今天 status pills, 最近一期 card, branded empty states.
    /// Platform-card 今天 / N 天 pills are checked with real fixture data in +FollowerHome.
    @MainActor
    static func verifyCraftRound4UI() -> String? {
        // Status pills: one button per signal, in order, routed by id, judged-by note in the tooltip.
        let health = SystemHealth(signals: [
            .init(id: "followers", level: .attention, title: "粉丝数据", detail: "今天 3/8 个账号已更新", help: "按启用账号今天是否有生效快照判断。"),
            .init(id: "tikhub", level: .ok, title: "TikHub", detail: "已配置", help: "只看本机是否保存了密钥，未联网验证。"),
            .init(id: "sidecar", level: .off, title: "浏览器助手", detail: "未安装", help: "没有找到浏览器助手的程序目录。"),
            .init(id: "pending", level: .ok, title: "待审", detail: "没有待审", help: "待审快照与提议。"),
        ])
        let bar = SystemHealthBar()
        var activated: [String] = []
        bar.onActivate = { activated.append($0) }
        bar.update(health)
        let buttons = bar.arrangedSubviews.compactMap { $0 as? NSButton }
        guard buttons.map({ $0.identifier?.rawValue ?? "" }) == ["followers", "tikhub", "sidecar", "pending"],
              buttons[1].toolTip?.contains("未联网验证") == true,
              buttons[0].attributedTitle.string == "● 粉丝数据 今天 3/8 个账号已更新" else { return "craft-ui4: status pills" }
        buttons[1].performClick(nil)
        guard activated == ["tikhub"] else { return "craft-ui4: status pill should report its id" }
        guard SystemHealthBar.tint(.attention) == .systemOrange, SystemHealthBar.tint(.ok) == .systemGreen else { return "craft-ui4: pill colours" }

        // 最近一期: hidden without an episode; share bar only when two platforms have plays; click opens it.
        let card = LatestEpisodeCard()
        card.update(nil)
        guard card.isHidden else { return "craft-ui4: latest episode card must hide without a published episode" }
        let summary = LatestEpisodeSummary(
            itemID: "ep-1", title: "十个 Bot 组", publishedDay: "2026-11-17", coverPath: nil,
            platforms: [.init(platform: "小红书", views: 12_000, likes: 300, comments: 20, shares: nil, saves: 40, url: nil),
                        .init(platform: "B站", views: 8_000, likes: 120, comments: nil, shares: nil, saves: nil, url: "https://example.invalid/b")],
            totalViews: 20_000, previousTotalViews: 16_000, followerGainOnPublishDay: 86)
        card.update(summary)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let views = all(card)
        guard !card.isHidden, views.contains(where: { $0 is PlatformShareBar }),
              views.compactMap({ $0 as? PillLabel }).map(\.text) == ["比上一期 +25%", "发布当天涨粉 +86"],
              views.compactMap({ $0 as? NSTextField }).contains(where: { $0.stringValue == "赞 300 · 评 20 · 藏 40" })
        else { return "craft-ui4: latest episode content" }
        guard LatestEpisodeCard.comparison(900, previous: 1_000) == -10, LatestEpisodeCard.comparison(5, previous: 0) == nil,
              LatestEpisodeCard.dayText("2026-11-07") == "11月7日" else { return "craft-ui4: latest episode maths" }
        var opened: String?
        card.onOpen = { opened = $0 }
        guard card.accessibilityPerformPress(), opened == "ep-1" else { return "craft-ui4: latest episode should open in 复盘" }

        // Branded empty states: the workspace tile at 40 pt; inline ones keep the tertiary symbol.
        let branded = all(PanelUI.makeEmptyState(symbol: "tray", brand: .studio, title: "选一条内容开始写", subtitle: "从左侧列表选择"))
        guard branded.compactMap({ $0 as? NSImageView }).contains(where: { $0.image === BrandGlyphs.tile(for: .studio, size: 40) }) else {
            return "craft-ui4: branded empty state"
        }
        let quiet = all(PanelUI.makeEmptyState(symbol: "film.stack", title: "暂无分镜镜头", subtitle: "从脚本拆分"))
        guard quiet.compactMap({ $0 as? NSImageView }).contains(where: { $0.contentTintColor == .tertiaryLabelColor }) else {
            return "craft-ui4: inline empty states stay quiet"
        }
        return nil
    }
}

extension AppDelegate {
    /// Round 5 (Claude): 账号 grouped as 账号 → 平台; sidebar without a focus box.
    @MainActor
    static func verifyCraftRound5UI(store: WorkspaceStore) -> String? {
        let brand = "分组测试账号"
        guard case .success(let first) = store.createAccount(brand: brand, platform: "B站", displayName: "分组测试"),
              case .success(let second) = store.createAccount(brand: brand, platform: "小红书", displayName: "分组测试") else {
            return "craft-ui5: account fixtures"
        }
        defer {
            _ = store.deleteAccount(id: first.id)
            _ = store.deleteAccount(id: second.id)
        }
        store.selectedAccountID = second.id
        let view = AccountsWorkspaceView(store: store)
        view.reload()
        guard view.selectedBrand == brand, view.brandCards[brand] != nil,
              Set(view.platformRows.keys) == [first.id, second.id] else {
            return "craft-ui5: 账号 card should list its two platforms (\(view.platformRows.keys.sorted()))"
        }
        guard view.brandCards.count == Set(store.accounts.map(\.brand)).count else { return "craft-ui5: one card per 账号" }
        let menuTitles = view.makeBrandMenu(brand).items.map(\.title)
        guard menuTitles.contains("添加平台…"), menuTitles.contains("重命名账号…"), menuTitles.contains("删除账号…") else {
            return "craft-ui5: 账号 menu \(menuTitles)"
        }
        guard view.renameBrand(brand, to: brand + "2"),
              store.accounts.filter({ $0.brand == brand + "2" }).count == 2 else { return "craft-ui5: rename moves every platform" }
        guard BrandAvatarView.colour(for: "墨点实验室") == BrandAvatarView.colour(for: "墨点实验室") else { return "craft-ui5: avatar colour" }

        let sidebar = SidebarPaneController(store: store)
        _ = sidebar.view
        func tables(_ v: NSView) -> [NSTableView] { ((v as? NSTableView).map { [$0] } ?? []) + v.subviews.flatMap(tables) }
        guard let list = tables(sidebar.view).first, list.focusRingType == .none, list.enclosingScrollView != nil else {
            return "craft-ui5: sidebar list must sit in a scroll view without a focus ring"
        }
        return verifyCraftRound6UI(store: store)
    }
}
