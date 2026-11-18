import AppKit

private final class DashboardButton: NSButton {
    var handler: (() -> Void)?
    init(_ title: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero); self.title = title; bezelStyle = .rounded; target = self; action = #selector(tapped)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func tapped() { handler?() }
}

final class FollowerDashboard: NSView, NSTextFieldDelegate {
    let store: WorkspaceStore
    let stack: NSStackView
    let status = NSTextField(wrappingLabelWithString: "")
    let note = NSTextField()
    var browse: (() -> Void)?
    var manage: (() -> Void)?
    private var busy = false
    private var attempted = ""
    private var context = ""
    private var contextTitle = "全部账号"
    private var drafts = [String:String]()
    lazy var noteDrafts = EditDrafts(store: store)
    private var works = [FollowerWork]()
    private var activeAccount: AccountRecord?
    private var choices = [(String,String,String,String,String?)]()
    private var query = ""
    private var avatarURLs = [String:URL]()
    private let images = NSCache<NSURL,NSImage>()
    private var failures = [String:String]()

    init(store: WorkspaceStore) {
        self.store = store
        let (scroll, stack) = PanelUI.makeScrollStack(); self.stack = stack
        super.init(frame: .zero); PanelUI.pinFill(scroll, inside: self)
        note.placeholderString = "下一条想试什么？写一句就好"; note.target = self; note.action = #selector(saveNote)
        note.delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    private func change(_ key: String, _ value: Any) throws {
        let previous = store.rawState[key]; store.rawState[key] = value
        do { try store.persist(reason: "follower_dashboard") } catch { store.rawState[key] = previous; throw error }
    }
    private func binding(_ account: AccountRecord) -> String? {
        let bindings = store.rawState["platformBindings"] as? [String:[String:String]] ?? [:]
        if let bound = bindings[account.id], bound["platform"] == account.platform { return bound["id"] }
        if account.id == "acct_modian_bilibili", account.displayName == "墨点实验室", account.platform == "B站", account.url.isEmpty || account.url == "https://space.bilibili.com/602666692" { return "602666692" }; return nil
    }
    private func row(_ views: [NSView]) {
        let line = NSStackView(views: views); line.spacing = 8; line.alignment = .centerY; PanelUI.addFullWidthRow(line,to:stack)
    }
    private func avatarView(_ platform: String,_ id: String) -> NSImageView {
        let view = NSImageView(); view.image = NSImage(systemSymbolName:"person.crop.circle",accessibilityDescription:"账号头像"); view.widthAnchor.constraint(equalToConstant:28).isActive = true; view.heightAnchor.constraint(equalToConstant:28).isActive = true
        if let url = avatarURLs[platform+":"+id] {
            if let image = images.object(forKey:url as NSURL) { view.image = image } else { Task { [weak self,weak view] in
                guard let (data,response) = try? await IntegrationHTTP.production(URLRequest(url:url,timeoutInterval:8)), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 3_000_000, let image = NSImage(data:data) else { return }; self?.images.setObject(image,forKey:url as NSURL); view?.image = image
            } }
        }; return view
    }
    private func button(_ title: String, _ handler: @escaping () -> Void) -> NSButton {
        let button = DashboardButton(title, handler); button.isEnabled = !busy; return button
    }
    private func scope(_ key: String, _ title: String) {
        drafts[context] = note.stringValue; context = key; contextTitle = title; note.stringValue = drafts[key] ?? ""
    }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === note else { return }
        drafts[context] = note.stringValue
        let key = "follower-note:\(context)"
        if note.stringValue.isEmpty { noteDrafts.clear(key) }
        else { noteDrafts.schedule(key: key, text: note.stringValue) }
    }

    func restoreNote(scope: String, text: String) {
        drafts[scope] = text
        if context == scope { note.stringValue = text }
    }
    func reload() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let refreshButton = button("刷新全部") { [weak self] in self?.refresh(manual: true) }
        refreshButton.toolTip = "每月共用 $1 上限 · 每次查询保守预留 $0.01，包含失败或中断的请求。"
        row([PanelUI.makeSectionTitle("平台粉丝"), NSView(), button("添加账号…") { [weak self] in self?.searchPrompt() }, refreshButton])
        if !status.stringValue.isEmpty { row([status]) }
        for platform in FollowerAPI.platforms {
            let accounts = store.accounts.filter { $0.platform == platform && $0.enabled }
            guard !accounts.isEmpty else { continue }
            let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
            let group = NSStackView()
            group.orientation = .vertical
            group.alignment = .leading
            group.spacing = 6
            PanelUI.pin(group, inside: card, insets: NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14))
            group.addArrangedSubview(PanelUI.makeSectionTitle(platform, size: 13))
            for account in accounts {
                let snaps = store.accountSnapshots.filter { $0.accountId == account.id && $0.status == "active" && $0.date <= FollowerAPI.day() }
                let latest = snaps.last
                var delta = "缺少对照"
                if let latest, let previous = Calendar.current.date(byAdding:.day,value:-7,to:Date()), latest.date == FollowerAPI.day(), let baseline = snaps.last(where:{ $0.date == FollowerAPI.day(previous) }) { let diff = latest.followers - baseline.followers; delta = "较一周前 \(diff >= 0 ? "+" : "")\(diff)" }
                let name = NSTextField(labelWithString: account.displayName)
                name.lineBreakMode = .byTruncatingTail
                name.toolTip = account.displayName
                name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let metrics = PanelUI.makeCaption(latest.map { "\(platform == "YouTube" ? "约 " : "")\($0.followers.formatted()) · \(delta)" } ?? "—", size: 12)
                metrics.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                metrics.toolTip = latest.map { "数据日期：\($0.date)" }
                let bound = binding(account) != nil
                let action = button(bound ? "最近作品" : "确认账号…") { [weak self] in
                    if bound { self?.openWorks(account) } else { self?.searchPrompt(account) }
                }
                let accountRow = NSStackView(views: [name, metrics, NSView(), action])
                accountRow.alignment = .centerY
                accountRow.spacing = 8
                accountRow.setCustomSpacing(16, after: name)
                PanelUI.addFullWidthRow(accountRow, to: group)
                name.widthAnchor.constraint(equalTo: group.widthAnchor, multiplier: 0.28).isActive = true
                if let error = failures[account.id] {
                    PanelUI.addFullWidthRow(NSTextField(wrappingLabelWithString: error), to: group)
                }
            }
            PanelUI.addFullWidthRow(card, to: stack)
        }
        if !choices.isEmpty {
            row([PanelUI.makeSectionTitle("认领搜索结果"),NSView(),button("都不是／换主页链接…") { [weak self] in self?.searchPrompt() }]); for choice in choices {
                row([avatarView(choice.0,choice.1),NSTextField(labelWithString:"\(choice.0) · \(choice.2) · \(choice.3)"),NSView(),button("看最近作品") { [weak self] in self?.preview(choice.0,choice.1) },button("这是我的") { [weak self] in self?.claim(choice) }])
            }
        }
        if let account = activeAccount {
            row([PanelUI.makeSectionTitle("\(account.platform) · \(account.displayName)的作品"),NSView(),button("返回全部账号") { [weak self] in self?.activeAccount = nil; self?.works = []; self?.scope("","全部账号"); self?.reload() }]); for work in works { workRow(work, account: account) }
        }
        row([PanelUI.makeSectionTitle("一句话复盘 · \(contextTitle)",size:13)]); row([note,button("保存") { [weak self] in self?.saveNote() }]); let notes = store.rawState["followerReviewNotes"] as? [[String:String]] ?? []; for entry in notes.filter({ ($0["scope"] ?? "") == context }).suffix(5).reversed() { row([NSTextField(wrappingLabelWithString:(entry["date"] ?? "")+"  "+(entry["text"] ?? ""))]) }
        row([button("历史作品复盘…") { [weak self] in self?.browse?() },button("账号管理…") { [weak self] in self?.manage?() },NSView()]);
        if store.integrationCredentials.usesKeychain, attempted != FollowerAPI.day(), window != nil, !busy { attempted = FollowerAPI.day(); refresh(manual:false) }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { DispatchQueue.main.async { [weak self] in self?.reload() } } }
    @objc private func saveNote() {
        let value = note.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { window?.makeFirstResponder(note); return }
        var notes = store.rawState["followerReviewNotes"] as? [[String: String]] ?? []
        notes.append(["scope": context, "text": value, "date": FollowerAPI.day()])
        do {
            try change("followerReviewNotes", notes)
            noteDrafts.clear("follower-note:\(context)")
            note.stringValue = ""
            drafts[context] = nil
            status.stringValue = store.lastPersistWarning ?? "复盘已保存"
            reload()
        } catch {
            status.stringValue = "未保存：\(error.localizedDescription)"
        }
    }
    private func run(_ message: String, _ work: @escaping (String) async throws -> Void) {
        guard !busy else { return }; busy = true; status.stringValue = message; reload()
        Task { @MainActor in
            do { let key = try store.integrationCredentials.credential(for:.tikHub); try await work(key) } catch { status.stringValue = error.localizedDescription }; busy = false; reload()
        }
    }
    private func refresh(manual: Bool) {
        var attempts = store.rawState["followerAttemptDays"] as? [String:String] ?? [:]; let day = FollowerAPI.day()
        let accounts = store.accounts.filter { $0.enabled && binding($0) != nil && (manual || attempts[$0.id] != day) }; guard !accounts.isEmpty else { if manual { status.stringValue = "请先确认账号。"; reload() }; return }
        run("正在刷新粉丝数…") { key in
            var count = 0
            var budgetStatus: String?
            for account in accounts {
                guard let id = self.binding(account) else { continue }; attempts[account.id] = day; try self.change("followerAttemptDays",attempts)
                do { let profile = try await FollowerAPI.request(.profile,platform:account.platform,value:id,key:key); let value = try FollowerAPI.followers(profile,platform:account.platform); _ = try self.store.recordAccountSnapshot(accountId:account.id,date:FollowerAPI.day(),followers:value,source:"api:TikHub").get(); self.failures[account.id] = nil; count += 1 } catch {
                    let message = error.localizedDescription
                    if message.contains("预算已用完") {
                        budgetStatus = message
                        break
                    }
                    self.failures[account.id] = message
                }
            }
            let result = "已更新 \(count)/\(accounts.count) 个账号；未更新的保留原数据。"
            self.status.stringValue = budgetStatus.map { "\($0) \(result)" } ?? result
        }
    }
    func searchPrompt(_ existing: AccountRecord? = nil) {
        guard !busy else { return }; let alert = NSAlert(); alert.messageText = existing.map { "确认\($0.platform)账号" } ?? "添加平台账号"; alert.informativeText = "输入一次名称，或粘贴账号主页链接。"; let field = NSTextField(frame:NSRect(x:0,y:0,width:320,height:24)); field.stringValue = existing?.displayName ?? query; alert.accessoryView = field; alert.window.initialFirstResponder = field; alert.addButton(withTitle:"查找账号"); alert.addButton(withTitle:"取消"); guard alert.runModal() == .alertFirstButtonReturn else { return }; let value = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines); guard !value.isEmpty else { return }; query = value; choices = []
        let detector = try? NSDataDetector(types:NSTextCheckingResult.CheckingType.link.rawValue)
        if let url = detector?.firstMatch(in:value,range:NSRange(value.startIndex...,in:value))?.url, let host = url.host?.lowercased() {
            let parts = url.pathComponents.filter { $0 != "/" }; let platform: String?; let id = parts.last ?? ""
            let resolver: String?
            switch host { case "xhslink.com","xhslink.cn": resolver = "小红书"; case "v.douyin.com": resolver = "抖音"; case "www.youtube.com","youtube.com": resolver = parts.first == "channel" ? nil : "YouTube"; default: resolver = nil }
            if let resolver, existing == nil || existing?.platform == resolver { run("正在识别主页…") { key in let (id,name) = try await FollowerAPI.resolve(resolver,url:url,key:key); self.choices = [(resolver,id,existing?.displayName ?? name,id,existing?.id)]; self.status.stringValue = "请确认这个主页，或先查看最近作品。" }; return }
            switch host { case "space.bilibili.com" where parts.count == 1 && UInt64(id) != nil: platform = "B站"; case "www.douyin.com","douyin.com": platform = parts.count == 2 && parts.first == "user" ? "抖音" : nil; case "www.xiaohongshu.com","xiaohongshu.com": platform = parts.count == 3 && parts.prefix(2) == ["user","profile"] ? "小红书" : nil; case "www.youtube.com","youtube.com": platform = parts.count == 2 && parts.first == "channel" && id.hasPrefix("UC") ? "YouTube" : nil; default: platform = nil }
            guard let platform, !id.isEmpty, existing == nil || existing?.platform == platform else { status.stringValue = "未识别该平台的主页链接，请改用账号名称。"; reload(); return }; choices = [(platform,id,existing?.displayName ?? id,id,existing?.id)]; status.stringValue = "请确认主页账号。"; reload(); return
        }
        run("正在查找账号…") { key in
            var messages = [String]()
            for platform in existing.map({ [$0.platform] }) ?? FollowerAPI.platforms {
                do { let response = try await FollowerAPI.request(.search,platform:platform,value:value,key:key); let matches = FollowerAPI.candidates(response,platform:platform); for item in FollowerAPI.rows(response) { if let url = FollowerAPI.avatar(item), let id = FollowerAPI.text(item,["mid","sec_uid","channel_id","user_id","userid","id"]) { self.avatarURLs[platform+":"+id] = url } }; self.choices += matches.prefix(8).map { (platform,$0.0,$0.1,$0.2,existing?.id) }; if matches.isEmpty { messages.append("\(platform)：没有可确认的候选") } } catch { messages.append("\(platform)：\(error.localizedDescription)") }
            }; self.status.stringValue = (["找到 \(self.choices.count) 个候选，确认后才绑定。"] + messages).joined(separator:"\n")
        }
    }
    private func claim(_ choice: (String,String,String,String,String?)) {
        do {
            if store.accounts.contains(where:{ $0.platform == choice.0 && binding($0) == choice.1 }) { status.stringValue = "这个账号已经绑定，不会重复添加。"; return }
            let matches = store.accounts.filter { $0.platform == choice.0 && ($0.displayName == choice.2 || $0.displayName == query) && binding($0) == nil }; if matches.count > 1 && choice.4 == nil { status.stringValue = "本地有多个同名档案，请从对应行点「确认账号」。"; return }
            let account: AccountRecord
            if let existing = choice.4.flatMap(store.account(byID:)) ?? matches.first { account = existing } else { account = try store.createAccount(brand:choice.2,platform:choice.0,displayName:choice.2).get() }
            var bindings = store.rawState["platformBindings"] as? [String:[String:String]] ?? [:]; bindings[account.id] = ["id":choice.1,"platform":choice.0]; try change("platformBindings",bindings); choices.removeAll { $0.0 == choice.0 }; attempted = ""; status.stringValue = "已绑定 \(choice.0) · \(choice.2)"; reload()
        } catch { status.stringValue = error.localizedDescription }
    }
    private func preview(_ platform: String,_ id: String) {
        run("正在查最近作品…") { key in let found = FollowerAPI.works(try await FollowerAPI.request(.works,platform:platform,value:id,key:key)); self.status.stringValue = found.isEmpty ? "未返回可显示的作品。" : found.prefix(3).map(\.1).joined(separator:"\n") }
    }
    private func workRow(_ work: FollowerWork, account: AccountRecord) {
        let stats = [("播放", work.views), ("赞", work.likes), ("评论", work.comments)].compactMap { label, value in value.map { "\(label) \($0.formatted())" } }
        let caption = (stats.isEmpty ? ["暂无数据"] : stats).joined(separator: " · ")
        let linked = store.linkedItemID(platform: account.platform, workID: work.id) != nil
        let badge = PanelUI.makeCaption(linked ? "已关联" : "未关联", size: 11)
        badge.toolTip = linked ? "数据会写入该条目的复盘" : "在检查器里绑定这条作品的发布链接后，刷新即可写入复盘数据"
        let text = NSStackView(views: [NSTextField(wrappingLabelWithString: work.title), PanelUI.makeCaption(caption, size: 11)]); text.orientation = .vertical; text.alignment = .leading; text.spacing = 2
        row([text, NSView(), badge, button("写复盘") { [weak self] in self?.scope(account.id + ":" + work.id, work.title); self?.reload(); self?.window?.makeFirstResponder(self?.note) }])
    }
    private func openWorks(_ account: AccountRecord) {
        guard let id = binding(account) else { return }; activeAccount = account; scope(account.id,account.displayName); works = store.followerWorks(accountID: account.id)
        run("正在查最近作品…") { key in
            let found = FollowerAPI.workStats(try await FollowerAPI.request(.works,platform:account.platform,value:id,key:key), platform: account.platform)
            let report = try self.store.recordFollowerWorks(accountID: account.id, platform: account.platform, works: found)
            self.works = self.store.followerWorks(accountID: account.id)
            var summary = "拉到 \(report.fetched) 条，关联 \(report.matched) 条，新写入 \(report.snapshotsWritten) 条数据"
            if !report.unmatchedWorkIDs.isEmpty { summary += "；\(report.unmatchedWorkIDs.count) 条未关联" }
            self.status.stringValue = summary
        }
    }
}
