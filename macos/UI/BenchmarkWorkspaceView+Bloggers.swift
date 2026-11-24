import AppKit

/// Followed benchmark bloggers (对标博主) inside 对标: migrated & upgraded from 账号 so all bloggers across
/// 抖音 · B站 · 小红书 · YouTube live here, with median comparison against your own accounts and one-click
/// 「下载拉片」 on every recent work.
extension BenchmarkWorkspaceView {
    func renderBloggerDetail() {
        bloggerTargets.removeAll()
        bloggerDetailStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let allBloggers = store.benchmarkAccounts()
        refreshBloggersButton.isHidden = allBloggers.isEmpty
        refreshBloggersButton.isEnabled = !bloggerBusy && store.integrationCredentials.usesKeychain
        refreshBloggersButton.title = bloggerBusy ? "正在刷新…" : "全部刷新"
        addBloggerButton.isEnabled = !bloggerBusy && store.integrationCredentials.usesKeychain
        addBloggerButton.toolTip = store.integrationCredentials.usesKeychain ? "粘贴对标博主主页链接，自动识别平台" : "独立工作区不联网"

        guard let account = selectedBlogger else {
            bloggerDetailScroll.isHidden = true
            showEmptyDetail(
                title: "添加同赛道对标博主",
                subtitle: "支持抖音、B站、小红书、YouTube 主页链接。刷新后可对比作品表现，任意一条作品点「下载拉片」即可收进拉片库。"
            )
            return
        }
        detailEmptyHost.isHidden = true
        bloggerDetailScroll.isHidden = false

        let summary = store.benchmarkSummary(account)
        let accent = BrandGlyphs.gradient(for: .benchmarks).0

        // Header row
        let logo = NSImageView(image: PlatformLogo.image(for: account.platform, size: 24))
        logo.imageScaling = .scaleNone
        logo.setContentHuggingPriority(.required, for: .horizontal)

        let title = NSTextField(labelWithString: account.name)
        title.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let refreshOne = PanelUI.makePillButton(bloggerBusy ? "刷新中…" : "刷新数据", symbol: "arrow.clockwise",
                                                target: self, action: #selector(refreshSelectedBloggerTapped),
                                                tint: accent, style: .tinted)
        refreshOne.isEnabled = !bloggerBusy && store.integrationCredentials.usesKeychain
        refreshOne.toolTip = "消耗 \(BenchmarkRefresher.requestsPerAccount) 次 TikHub 额度，拉取粉丝数与最新作品"

        let header = NSStackView(views: [logo, title, NSView(), refreshOne])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 10

        if let url = account.url.flatMap(URL.init(string:)) {
            let target = ClosureTarget { _ in NSWorkspace.shared.open(url) }
            bloggerTargets.append(target)
            header.addArrangedSubview(PanelUI.makeInlineButton("主页 ↗", target: target, action: #selector(ClosureTarget.fire(_:))))
        }
        let removeBtn = PanelUI.makeInlineButton("移除…", target: self, action: #selector(removeSelectedBloggerTapped))
        removeBtn.contentTintColor = .systemRed
        header.addArrangedSubview(removeBtn)
        PanelUI.addFullWidthRow(header, to: bloggerDetailStack)

        // Facts & comparison caption
        var facts: [String] = [account.platform]
        if let followers = summary.followers { facts.append("粉丝 \(PanelUI.formatMetricNumber(followers, compact: true))") }
        if let delta = summary.weekDelta { facts.append("7 天 \(WeeklyReport.signed(delta))") }
        if let fetched = summary.worksFetchedAt { facts.append("\(AccountWorksSection.relative(fetched)) 更新") }
        if let theirs = summary.medianCount() {
            var compare = "近期作品中位数（\(summary.basis)）\(PanelUI.formatMetricNumber(Int(theirs.rounded()), compact: true))"
            if let (mine, basis) = ownMedian(for: account.platform), basis == summary.basis, mine > 0 {
                let ratio = theirs / mine
                compare += ratio >= 1.05 ? "，是你的 \(String(format: "%.1f", ratio)) 倍"
                    : ratio <= 0.95 ? "，你的是它的 \(String(format: "%.1f", 1 / ratio)) 倍" : "，和你差不多"
            }
            facts.append(compare)
        }
        let meta = PanelUI.makeCaption(bloggerStatus.isEmpty ? facts.joined(separator: " · ") : bloggerStatus, size: 12)
        meta.textColor = .secondaryLabelColor
        PanelUI.addFullWidthRow(meta, to: bloggerDetailStack)

        // Works heading
        let worksHeading = NSTextField(labelWithString: summary.works.isEmpty ? "近期作品" : "近期作品（\(summary.works.count) 条 · 点右侧一键下载拉片）")
        worksHeading.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        worksHeading.textColor = .labelColor
        PanelUI.addFullWidthRow(worksHeading, to: bloggerDetailStack)

        if summary.works.isEmpty {
            let hint = PanelUI.makeCaption("还没有拉取到近期作品，点上方「刷新数据」即可获取最新作品列表。", size: 12)
            PanelUI.addFullWidthRow(hint, to: bloggerDetailStack)
            return
        }

        let sortedWorks = summary.works.sorted { lhs, rhs in
            let left = summary.basis == "赞" ? (lhs.likes ?? 0) : (lhs.views ?? 0)
            let right = summary.basis == "赞" ? (rhs.likes ?? 0) : (rhs.views ?? 0)
            if left != right { return left > right }
            return (lhs.publishedAt ?? .distantPast) > (rhs.publishedAt ?? .distantPast)
        }
        for work in sortedWorks {
            PanelUI.addFullWidthRow(makeBloggerWorkCard(work, account: account, basis: summary.basis), to: bloggerDetailStack)
        }
    }

    private func makeBloggerWorkCard(_ work: FollowerWork, account: BenchmarkAccount, basis: String) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: true, raised: true)
        let titleLabel = NSTextField(wrappingLabelWithString: work.title)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        var stats: [String] = []
        if let views = work.views { stats.append("\(PanelUI.formatMetricNumber(views, compact: true)) 播放") }
        if let likes = work.likes { stats.append("赞 \(PanelUI.formatMetricNumber(likes, compact: true))") }
        if let comments = work.comments { stats.append("评 \(PanelUI.formatMetricNumber(comments, compact: true))") }
        if let published = work.publishedAt { stats.append(PublishedWorkFormat.day(published)) }
        if stats.isEmpty { stats.append(basis) }
        let meta = PanelUI.makeInlineCaption(stats.joined(separator: " · "), size: 11.5, horizontalCompression: .defaultLow)
        meta.textColor = .secondaryLabelColor

        let left = NSStackView(views: [titleLabel, meta])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 3
        left.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        left.setContentHuggingPriority(.init(1), for: .horizontal)
        titleLabel.widthAnchor.constraint(equalTo: left.widthAnchor).isActive = true

        let workURL = Self.resolvedWorkURL(for: work, platform: account.platform)
        let existing = workURL.flatMap { url in
            let parsed = try? BenchmarkVideoLink.extract(from: url)
            return store.findBenchmarkVideo(sourceURL: parsed?.url.absoluteString ?? url, canonicalID: parsed?.canonicalID ?? work.id, platform: account.platform)
        }

        let actions = NSStackView()
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 6
        actions.setContentHuggingPriority(.required, for: .horizontal)
        actions.setContentCompressionResistancePriority(.required, for: .horizontal)

        if let workURL, let openURL = URL(string: workURL) {
            let openTarget = ClosureTarget { _ in NSWorkspace.shared.open(openURL) }
            bloggerTargets.append(openTarget)
            actions.addArrangedSubview(PanelUI.makeInlineButton("原链 ↗", target: openTarget, action: #selector(ClosureTarget.fire(_:))))
        }

        let accent = BrandGlyphs.gradient(for: .benchmarks).0
        let collectTarget = ClosureTarget { [weak self] _ in
            self?.collectFromBloggerWork(work, account: account)
        }
        bloggerTargets.append(collectTarget)
        let collectBtn: PillButton
        if existing != nil {
            collectBtn = PanelUI.makePillButton("去拉片", symbol: "play.circle", target: collectTarget, action: #selector(ClosureTarget.fire(_:)),
                                                tint: .systemGreen, style: .quiet)
        } else {
            collectBtn = PanelUI.makePillButton("下载拉片", symbol: "arrow.down.circle", target: collectTarget, action: #selector(ClosureTarget.fire(_:)),
                                                tint: accent, style: .tinted)
            collectBtn.isEnabled = workURL != nil
            collectBtn.toolTip = workURL == nil ? "这条作品缺少可用链接" : "收进拉片库并自动下载本地 MP4"
        }
        actions.addArrangedSubview(collectBtn)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [left, spacer, actions])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        return card
    }

    func collectFromBloggerWork(_ work: FollowerWork, account: BenchmarkAccount) {
        guard let rawURL = Self.resolvedWorkURL(for: work, platform: account.platform) else { return }
        do {
            let parsed = try? BenchmarkVideoLink.extract(from: rawURL)
            let normalizedURL = parsed?.url.absoluteString ?? rawURL
            let video = try store.addBenchmarkVideo(
                platform: account.platform,
                sourceURL: normalizedURL,
                canonicalID: parsed?.canonicalID ?? work.id,
                author: account.name,
                title: work.title,
                publishedAt: work.publishedAt,
                views: work.views,
                likes: work.likes,
                comments: work.comments,
                shares: work.shares,
                collects: work.collects,
                sourceBenchmarkAccountID: account.id
            )
            openVideo(video.id)
            onMutated?()
            if !store.benchmarkVideoHasLocalFile(video) {
                startDownload(videoID: video.id)
            }
        } catch {
            bloggerStatus = error.localizedDescription
            renderBloggerDetail()
        }
    }

    static func resolvedWorkURL(for work: FollowerWork, platform: String) -> String? {
        if let url = work.url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty { return url }
        switch platform {
        case "B站": return work.id.hasPrefix("BV") ? "https://www.bilibili.com/video/\(work.id)" : nil
        case "抖音": return work.id.allSatisfy(\.isNumber) ? "https://www.douyin.com/video/\(work.id)" : nil
        case "小红书": return !work.id.isEmpty ? "https://www.xiaohongshu.com/explore/\(work.id)" : nil
        case "YouTube": return !work.id.isEmpty ? "https://www.youtube.com/watch?v=\(work.id)" : nil
        default: return nil
        }
    }

    private func ownMedian(for platform: String) -> (Double, String)? {
        let matchingAccounts = store.accounts.filter { PanelUI.displayPlatformName($0.platform) == PanelUI.displayPlatformName(platform) }
        guard !matchingAccounts.isEmpty else { return nil }
        let ids = Set(matchingAccounts.map(\.id))
        let works = store.allPublishedWorks().filter { work in
            guard ids.contains(work.accountID), let published = work.publishedAt else { return false }
            return Date().timeIntervalSince(published) >= 86_400
        }
        let basis = works.first?.reviewBasis.label ?? "播放"
        let values = works.compactMap { $0.reviewBasis.label == basis ? $0.reviewBasis.value.map(Double.init) : nil }
        return values.count >= 3 ? WorkComparison.median(values).map { ($0, basis) } : nil
    }

    // MARK: Blogger Actions

    @objc func addBloggerTapped() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "添加对标博主"
        alert.informativeText = "粘贴抖音、B站、小红书或 YouTube 主页链接（或 B站 UID），系统会自动识别平台。添加后会立即拉取粉丝数和近期作品（2 次 TikHub 额度）。"
        let platformPopup = NSPopUpButton(frame: NSRect(x: 0, y: 34, width: 320, height: 26))
        platformPopup.addItems(withTitles: ["自动识别平台", "抖音", "B站", "小红书", "YouTube"])
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "https://space.bilibili.com/… 或主页分享链接"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 64))
        box.addSubview(platformPopup)
        box.addSubview(field)
        alert.accessoryView = box
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let chosen = platformPopup.indexOfSelectedItem > 0 ? platformPopup.titleOfSelectedItem : nil
            self.addBlogger(input: field.stringValue, explicitPlatform: chosen)
        }
    }

    static func inferBloggerPlatform(from text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("bilibili.com") || lower.contains("b23.tv") || (text.allSatisfy(\.isNumber) && !text.isEmpty) { return "B站" }
        if lower.contains("douyin.com") || lower.hasPrefix("ms4") { return "抖音" }
        if lower.contains("xiaohongshu.com") || lower.contains("xhslink.") || text.range(of: #"^[0-9a-f]{24}$"#, options: .regularExpression) != nil { return "小红书" }
        if lower.contains("youtube.com") || lower.contains("youtu.be") || text.range(of: #"^UC[A-Za-z0-9_\-]{22}$"#, options: .regularExpression) != nil { return "YouTube" }
        return nil
    }

    private func addBlogger(input: String, explicitPlatform: String?) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let platform = explicitPlatform ?? Self.inferBloggerPlatform(from: text) else {
            bloggerStatus = "没识别出平台，请在下拉框中手动选择后再添加。"
            renderBloggerDetail()
            return
        }
        bloggerBusy = true
        bloggerStatus = "正在添加 \(platform) 对标博主…"
        reload()
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.bloggerBusy = false; self.reload() }
            do {
                var binding = BenchmarkAccount.parse(text, platform: platform)
                var name = ""
                if binding == nil {
                    let resolved = try await BenchmarkRefresher.resolve(text, platform: platform, store: self.store)
                    binding = resolved.id
                    name = resolved.name
                }
                guard let binding else { return }
                if self.store.accounts.contains(where: { PanelUI.displayPlatformName($0.platform) == platform
                    && FollowerRefreshCoordinator.binding(for: $0, in: self.store) == binding }) {
                    self.bloggerStatus = "这是你自己的账号，不用加成对标。"
                    return
                }
                let url = text.hasPrefix("http") ? text : nil
                let account = try self.store.addBenchmark(platform: platform, binding: binding, name: name, url: url)
                self.selectedBloggerID = account.id
                self.bloggerStatus = "正在拉取「\(account.name)」的粉丝与作品…"
                self.reload()
                self.bloggerStatus = (await BenchmarkRefresher.refresh(store: self.store, ids: [account.id])).summary
                self.onMutated?()
            } catch {
                self.bloggerStatus = error.localizedDescription
            }
        }
    }

    @objc func refreshAllBloggersTapped() {
        let ids = store.benchmarkAccounts().map(\.id)
        refreshBloggers(ids: ids)
    }

    @objc private func refreshSelectedBloggerTapped() {
        guard let id = selectedBloggerID else { return }
        refreshBloggers(ids: [id])
    }

    private func refreshBloggers(ids: [String]) {
        guard !ids.isEmpty, !bloggerBusy, store.integrationCredentials.usesKeychain else { return }
        bloggerBusy = true
        bloggerStatus = "正在刷新对标博主…"
        reload()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await BenchmarkRefresher.refresh(store: self.store, ids: ids)
            self.bloggerBusy = false
            self.bloggerStatus = outcome.summary
            self.reload()
            self.onMutated?()
        }
    }

    @objc private func removeSelectedBloggerTapped() {
        guard let account = selectedBlogger else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "移除对标博主「\(account.name)」？"
        alert.informativeText = "会删除已缓存的粉丝与近期作品记录；已经收进拉片库的视频和笔记不受影响。"
        alert.addButton(withTitle: "取消")
        let remove = alert.addButton(withTitle: "移除")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            do {
                try self.store.removeBenchmark(id: account.id)
                self.selectedBloggerID = nil
                self.bloggerStatus = ""
                self.reload()
                self.onMutated?()
            } catch {
                self.bloggerStatus = error.localizedDescription
                self.renderBloggerDetail()
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }
}
