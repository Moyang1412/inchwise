import AppKit

/// 评论区 in a work's 复盘: what the audience said, read through the brand's signed-in browser and kept on this Mac.
/// Most-liked first; each comment's 楼中楼 under it. 「拉取评论」 reads just this work again.
extension WorkReviewView {
    static let collapsedCommentCount = 8
    static let collapsedReplyCount = 3
    /// More than this many rows (comments and 楼中楼 together) makes the page slow to lay out; the rest stay in the file.
    static let maxShownRows = 300

    func buildCommentsSection() {
        commentsHost.orientation = .vertical
        commentsHost.alignment = .leading
        commentsHost.spacing = 16
        commentsHost.setHuggingPriority(.init(1), for: .horizontal)
    }

    /// `ifChanged`: from a whole-page redraw — the section stays as it is when nothing it shows has changed (laying
    /// out a few hundred comments again was most of a 复盘 reload).
    func renderComments(for work: PublishedWork, ifChanged: Bool = false) {
        let supported = WorkComments.slug(for: work.platform) != nil
        let stamped = supported ? WorkComments.loadStamped(root: store.appRoot, accountID: work.accountID, workID: work.workID) : nil
        let file = stamped?.file
        let fetching = commentsFetchingWorkIDs.contains(work.id)

        let title = PanelUI.makeSectionTitle("评论区", size: 15)
        var captionText: String
        if !supported {
            captionText = "\(PanelUI.displayPlatformName(work.platform)) 的评论还拉不了，目前支持 B站、抖音、小红书、YouTube"
        } else if let file {
            let replies = file.replyCount
            captionText = "\(file.comments.count) 条" + (replies > 0 ? " · 楼中楼 \(replies) 条" : "")
                + " · \(AccountWorksSection.relative(file.fetchedAt))拉取"
        } else {
            captionText = "还没拉取，会用「\(work.brand)」在浏览器助手里登录的账号去读"
        }
        if fetching { captionText = "正在用浏览器助手读评论（约半分钟到几分钟）…" }
        let caption = PanelUI.makeInlineCaption(captionText, size: 12, horizontalCompression: .defaultLow)
        let key = [work.id, work.accountID, stamped?.stamp ?? "-", captionText, commentsStatus[work.id] ?? "",
                   commentsExpandedWorkID == work.id ? "open" : ""].joined(separator: "\u{1}")
        if ifChanged, key == renderedCommentsKey, !commentsHost.arrangedSubviews.isEmpty { return }
        renderedCommentsKey = key
        commentsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        caption.textColor = .secondaryLabelColor
        caption.toolTip = captionText
        var headerViews: [NSView] = [title, caption, NSView()]
        if supported {
            let button = PanelUI.makeActionButton(fetching ? "正在拉取…" : (file == nil ? "拉取评论" : "重新拉取"),
                                                  target: self, action: #selector(fetchCommentsTapped))
            button.controlSize = .small
            button.isEnabled = !fetching
            button.setAccessibilityLabel("拉取这条作品的评论")
            headerViews.append(button)
        }
        let header = NSStackView(views: headerViews)
        header.alignment = .firstBaseline
        header.spacing = 8
        PanelUI.addFullWidthRow(header, to: commentsHost)

        if let status = commentsStatus[work.id], !fetching {
            let line = PanelUI.makeCaption(status, size: 12)
            line.textColor = .secondaryLabelColor
            PanelUI.addFullWidthRow(line, to: commentsHost)
        }
        guard let file else { return }
        if file.comments.isEmpty {
            let empty = PanelUI.makeCaption(file.closed == true ? "这条作品没有开放评论。" : "还没有人评论。", size: 12)
            empty.textColor = .tertiaryLabelColor
            PanelUI.addFullWidthRow(empty, to: commentsHost)
            return
        }

        renderCommentInsights(file.comments)
        let expanded = commentsExpandedWorkID == work.id
        let ordered = WorkComments.ordered(file.comments)
        var budget = expanded ? Self.maxShownRows : Int.max
        var shownCount = 0
        var cutShort = false
        for comment in ordered.prefix(expanded ? ordered.count : Self.collapsedCommentCount) {
            guard budget > 0 else { cutShort = true; break }
            let replies = comment.replies?.count ?? 0
            let replyLimit = expanded ? min(replies, budget - 1) : Self.collapsedReplyCount
            if expanded, replyLimit < replies { cutShort = true }
            budget -= 1 + min(replies, replyLimit)
            shownCount += 1
            PanelUI.addFullWidthRow(commentView(comment, expanded: expanded, replyLimit: replyLimit), to: commentsHost)
        }
        var footer: [String] = []
        if expanded, cutShort { footer.append("这里只显示前 \(shownCount) 条（含楼中楼共 \(Self.maxShownRows) 行），其余在本机评论文件里") }
        if file.truncated { footer.append("评论太多，这次只拉了最新的一部分") }
        footer.append("评论和评论人的名字只存在这台 Mac 上，不会发到小组件或飞书")
        if ordered.count > Self.collapsedCommentCount || file.replyCount > 0 {
            let more = PanelUI.makeInlineButton(expanded ? "收起" : "展开全部 \(ordered.count) 条和楼中楼",
                                                target: self, action: #selector(toggleCommentsExpanded))
            // Its own width, at the left: a button hugs its title at required priority, so a full-width row would
            // make the whole page as narrow as the button.
            commentsHost.addArrangedSubview(more)
        }
        let note = PanelUI.makeCaption(footer.joined(separator: "。") + "。", size: 11)
        note.textColor = .tertiaryLabelColor
        PanelUI.addFullWidthRow(note, to: commentsHost)
    }

    /// 评论洞察 above the comments: how many ask something, praise or complain, the words that keep coming up, and the
    /// most-liked questions — the next video's topics. Worked out on this Mac from the pulled file.
    private func renderCommentInsights(_ comments: [WorkComment]) {
        let insights = CommentInsights.make(comments, keywordLimit: 5, questionLimit: 3)
        guard insights.total >= Self.insightMinimum else { return }
        var summary = insights.summary
        if !insights.keywords.isEmpty { summary += " · 常提到：" + insights.keywords.map(\.0).joined(separator: "、") }
        let card = NSStackView()
        card.identifier = NSUserInterfaceItemIdentifier("work-review.comment-insights")
        card.orientation = .vertical
        card.alignment = .leading
        card.spacing = 4
        let line = PanelUI.makeCaption(summary, size: 12)
        line.textColor = .secondaryLabelColor
        PanelUI.addFullWidthRow(line, to: card)
        for question in insights.questions {
            let likes = question.likes > 0 ? "（♥ \(PanelUI.formatMetricNumber(question.likes, compact: true))）" : ""
            let ask = PanelUI.makeInlineCaption("问：" + question.text.split(whereSeparator: \.isNewline).joined(separator: " ") + likes,
                                                size: 12, horizontalCompression: .defaultLow)
            ask.lineBreakMode = .byTruncatingTail
            ask.toolTip = question.text
            PanelUI.addFullWidthRow(ask, to: card)
        }
        // A 2 pt accent rule on the left, the text 10 pt in from it.
        card.edgeInsets = NSEdgeInsetsZero
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        let rule = ThemedLayerView()
        rule.dynamicBackgroundProvider = { NSColor.controlAccentColor.withAlphaComponent(0.5) }
        rule.translatesAutoresizingMaskIntoConstraints = false
        card.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(rule)
        host.addSubview(card)
        NSLayoutConstraint.activate([
            rule.leadingAnchor.constraint(equalTo: host.leadingAnchor), rule.widthAnchor.constraint(equalToConstant: 2),
            rule.topAnchor.constraint(equalTo: host.topAnchor, constant: 2), rule.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -2),
            card.leadingAnchor.constraint(equalTo: rule.trailingAnchor, constant: 10), card.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            card.topAnchor.constraint(equalTo: host.topAnchor, constant: 2), card.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -2),
        ])
        PanelUI.addFullWidthRow(host, to: commentsHost)
        commentsHost.setCustomSpacing(12, after: host)
    }

    /// Fewer comments than this: read them, there's nothing to sum up.
    static let insightMinimum = 5

    private func commentView(_ comment: WorkComment, expanded: Bool, replyLimit: Int = 0, isReply: Bool = false) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.setHuggingPriority(.init(1), for: .horizontal)

        let name = NSTextField(labelWithString: comment.author.isEmpty ? "（未显示名字）" : comment.author)
        name.font = NSFont.systemFont(ofSize: isReply ? 11 : 12, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        var metaParts: [String] = []
        if let time = Self.commentTime(comment) { metaParts.append(time) }
        if let ip = comment.ip, !ip.isEmpty { metaParts.append(ip) }
        let meta = PanelUI.makeInlineCaption(metaParts.joined(separator: " · "), size: 11, horizontalCompression: .defaultLow)
        meta.textColor = .tertiaryLabelColor
        var lineViews: [NSView] = [name, meta, NSView()]
        if let likes = comment.likes, likes > 0 {
            let like = PanelUI.makeInlineCaption("赞 \(PanelUI.formatMetricNumber(likes, compact: true))", size: 11)
            like.textColor = .secondaryLabelColor
            lineViews.append(like)
        }
        let line = NSStackView(views: lineViews)
        line.alignment = .firstBaseline
        line.spacing = 6
        line.setHuggingPriority(.init(1), for: .horizontal)
        PanelUI.addFullWidthRow(line, to: stack)

        let text = SelfSizingWrapLabel(wrappingLabelWithString: comment.text)
        text.font = NSFont.systemFont(ofSize: isReply ? 12 : 13)
        text.textColor = .labelColor
        text.isSelectable = true
        // Wrapping text takes the column's width, never sets it: otherwise the whole 复盘 page narrows to it.
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        PanelUI.addFullWidthRow(text, to: stack)

        let replies = comment.replies ?? []
        if !isReply, !replies.isEmpty {
            // 楼中楼 sit under their comment, indented behind a thin rule, the way the platforms nest them.
            let indent: CGFloat = 12
            let thread = NSStackView()
            thread.orientation = .vertical
            thread.alignment = .leading
            thread.spacing = 8
            thread.edgeInsets = NSEdgeInsets(top: 4, left: indent, bottom: 0, right: 0)
            thread.setHuggingPriority(.init(1), for: .horizontal)
            func addIndented(_ view: NSView) {
                view.translatesAutoresizingMaskIntoConstraints = false
                thread.addArrangedSubview(view)
                view.widthAnchor.constraint(equalTo: thread.widthAnchor, constant: -indent).isActive = true
            }
            let shown = replies.prefix(max(0, replyLimit))
            for reply in shown { addIndented(commentView(reply, expanded: expanded, isReply: true)) }
            let hidden = max(replies.count, comment.replyTotal ?? 0) - shown.count
            if hidden > 0 {
                let notPulled = expanded && shown.count == replies.count
                let rest = PanelUI.makeInlineCaption(notPulled ? "还有 \(hidden) 条回复没拉到" : "还有 \(hidden) 条回复", size: 11)
                rest.textColor = .tertiaryLabelColor
                addIndented(rest)
            }
            let rule = NSBox()
            rule.boxType = .separator
            rule.translatesAutoresizingMaskIntoConstraints = false
            // A separator box wants to be 1 pt tall; left at that, it squashes the replies down to their name lines.
            rule.setContentHuggingPriority(.init(1), for: .vertical)
            rule.setContentCompressionResistancePriority(.init(1), for: .vertical)
            thread.addSubview(rule)
            NSLayoutConstraint.activate([
                rule.widthAnchor.constraint(equalToConstant: 1),
                rule.leadingAnchor.constraint(equalTo: thread.leadingAnchor, constant: 2),
                rule.topAnchor.constraint(equalTo: thread.topAnchor, constant: 6),
                rule.bottomAnchor.constraint(equalTo: thread.bottomAnchor, constant: -2),
            ])
            PanelUI.addFullWidthRow(thread, to: stack)
        }
        return stack
    }

    /// 「11月18日 14:20」 (with the year when it isn't this year); YouTube's 「约 2周前」 as it said it.
    static func commentTime(_ comment: WorkComment) -> String? {
        if comment.timeApproximate == true, let text = comment.timeText, !text.isEmpty { return "约 " + text }
        guard let time = comment.time else { return nil }
        let sameYear = Calendar.current.component(.year, from: time) == Calendar.current.component(.year, from: Date())
        return (sameYear ? commentDayFormatter : commentYearFormatter).string(from: time)
    }

    private static let commentDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()
    private static let commentYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 HH:mm"
        return f
    }()

    @objc func toggleCommentsExpanded() {
        guard let work = selectedWork else { return }
        commentsExpandedWorkID = commentsExpandedWorkID == work.id ? nil : work.id
        if window != nil { Motion.crossfade(commentsHost, duration: Motion.reveal, key: "comments.toggle") }
        renderComments(for: work)
    }

    @objc func fetchCommentsTapped() {
        guard let work = selectedWork, let slug = WorkComments.slug(for: work.platform) else { return }
        guard let profile = SidecarBridgeService.profile(for: work.brand, in: SidecarBridgeService.shared.profileNames()) else {
            commentsStatus[work.id] = "浏览器助手里还没有「\(work.brand)」的专用浏览器：先到「账号」页的浏览器助手里设置并登录。"
            renderComments(for: work)
            return
        }
        commentsFetchingWorkIDs.insert(work.id)
        commentsStatus[work.id] = nil
        renderComments(for: work)
        SidecarBridgeService.shared.collectComments(brand: profile, targetBrand: work.brand, work: "\(slug):\(work.workID)",
                                                    appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            self.commentsFetchingWorkIDs.remove(work.id)
            let summary = WorkComments.summary(from: res.output)
            if res.ok {
                // The work's own file says how many; only a problem needs words here.
                self.commentsStatus[work.id] = summary.flatMap { $0.hasPrefix("拉到") && !$0.contains("\n") ? nil : $0 }
            } else {
                self.commentsStatus[work.id] = "拉取失败：" + (res.errorText.isEmpty ? (summary ?? res.output) : res.errorText).prefix(200)
            }
            if self.selectedWork?.id == work.id { self.renderComments(for: work) }
        }
    }
}
