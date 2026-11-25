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
        let aiLoading = aiInsightLoadingWorkIDs.contains(work.id)
        let aiError = aiInsightErrorByWorkID[work.id] ?? ""
        let cachedAI: AICommentInsight? = {
            guard let stamp = stamped?.stamp, let entry = aiInsightByWorkID[work.id], entry.stamp == stamp else { return nil }
            return entry.insight
        }()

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
        let key = [
            work.id,
            work.accountID,
            stamped?.stamp ?? "-",
            captionText,
            commentsStatus[work.id] ?? "",
            commentsExpandedWorkID == work.id ? "open" : "",
            aiLoading ? "ai-loading" : (cachedAI == nil ? "ai-none" : "ai-\(cachedAI!.generatedAt.timeIntervalSince1970)"),
            aiError,
        ].joined(separator: "\u{1}")
        if ifChanged, key == renderedCommentsKey, !commentsHost.arrangedSubviews.isEmpty { return }
        renderedCommentsKey = key
        commentsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        caption.textColor = .secondaryLabelColor
        caption.toolTip = captionText
        var headerViews: [NSView] = [title, caption, NSView()]
        if let file, !file.comments.isEmpty {
            let aiButton = PanelUI.makePillButton(
                aiLoading ? "AI 分析中…" : (cachedAI == nil ? "AI 总结评论洞察" : "重新 AI 总结"),
                symbol: "sparkles",
                target: self,
                action: #selector(summarizeCommentsWithAITapped),
                tint: BrandGlyphs.gradient(for: .insights).0,
                style: .tinted
            )
            aiButton.controlSize = .small
            aiButton.isEnabled = !aiLoading
            aiButton.identifier = NSUserInterfaceItemIdentifier("work-review.ai-comment-insights")
            aiButton.toolTip = "用 DeepSeek 对已拉取的本地评论提炼观众夸点、痛点与高频追问选题（仅发送匿名评论文本）"
            headerViews.append(aiButton)
        }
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
        if !aiError.isEmpty && !aiLoading {
            let errLabel = PanelUI.makeCaption("AI 评论洞察失败：" + aiError, size: 12)
            errLabel.textColor = .systemOrange
            PanelUI.addFullWidthRow(errLabel, to: commentsHost)
        }
        if let cachedAI {
            renderAICommentInsightCard(cachedAI)
        }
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
        rule.dynamicBackgroundProvider = { SketchStyle.inkStrongBorder }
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

    private func renderAICommentInsightCard(_ insight: AICommentInsight) {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: true, raised: false)
        card.identifier = NSUserInterfaceItemIdentifier("work-review.ai-insight-card")
        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6

        let heading = NSTextField(labelWithString: "AI 评论洞察 · 基于 \(insight.analyzedCommentCount) 条匿名评论")
        heading.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        heading.textColor = .labelColor

        let fillButton = PanelUI.makePillButton(
            "一键填入「下次怎么改」",
            symbol: "square.and.pencil",
            target: self,
            action: #selector(fillAIInsightIntoImprovementsTapped),
            tint: BrandGlyphs.gradient(for: .insights).0,
            style: .quiet
        )
        fillButton.controlSize = .small
        fillButton.identifier = NSUserInterfaceItemIdentifier("work-review.fill-ai-improvement")
        let topRow = NSStackView(views: [heading, NSView(), fillButton])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8
        PanelUI.addFullWidthRow(topRow, to: content)

        func addBulletLine(title: String, items: [String]) {
            guard !items.isEmpty else { return }
            let line = PanelUI.makeCaption("\(title)：" + items.joined(separator: "；"), size: 12)
            line.textColor = .secondaryLabelColor
            PanelUI.addFullWidthRow(line, to: content)
        }
        addBulletLine(title: "观众夸点", items: insight.praisePoints)
        addBulletLine(title: "痛点与槽点", items: insight.painPoints)
        addBulletLine(title: "高频追问选题", items: insight.topicIdeas)
        if !insight.nextImprovement.isEmpty {
            let suggestion = PanelUI.makeCaption("改进建议：" + insight.nextImprovement, size: 12)
            suggestion.textColor = .labelColor
            PanelUI.addFullWidthRow(suggestion, to: content)
        }

        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        let rule = ThemedLayerView()
        rule.dynamicBackgroundProvider = { SketchStyle.inkStrongBorder }
        rule.translatesAutoresizingMaskIntoConstraints = false
        card.translatesAutoresizingMaskIntoConstraints = false
        PanelUI.pin(content, inside: card, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        host.addSubview(rule)
        host.addSubview(card)
        NSLayoutConstraint.activate([
            rule.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            rule.widthAnchor.constraint(equalToConstant: 2),
            rule.topAnchor.constraint(equalTo: host.topAnchor, constant: 2),
            rule.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -2),
            card.leadingAnchor.constraint(equalTo: rule.trailingAnchor, constant: 8),
            card.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            card.topAnchor.constraint(equalTo: host.topAnchor),
            card.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        PanelUI.addFullWidthRow(host, to: commentsHost)
        commentsHost.setCustomSpacing(12, after: host)
    }

    @objc func summarizeCommentsWithAITapped() {
        guard let work = selectedWork,
              WorkComments.slug(for: work.platform) != nil,
              let stamped = WorkComments.loadStamped(root: store.appRoot, accountID: work.accountID, workID: work.workID),
              !stamped.file.comments.isEmpty else { return }
        aiInsightTasks[work.id]?.cancel()
        aiInsightGenerations[work.id, default: 0] &+= 1
        let generation = aiInsightGenerations[work.id, default: 0]
        aiInsightLoadingWorkIDs.insert(work.id)
        aiInsightErrorByWorkID[work.id] = nil
        renderComments(for: work)
        aiInsightTasks[work.id] = Task { @MainActor [weak self] in
            await self?.runAICommentSummary(
                for: work,
                comments: stamped.file.comments,
                stamp: stamped.stamp,
                generation: generation
            )
        }
    }

    @MainActor
    func runAICommentSummary(for work: PublishedWork, comments: [WorkComment], stamp: String?, generation: UInt64? = nil) async {
        let activeGeneration: UInt64
        if let generation {
            guard generation == aiInsightGenerations[work.id, default: 0] else { return }
            if Task.isCancelled {
                aiInsightLoadingWorkIDs.remove(work.id)
                aiInsightTasks[work.id] = nil
                if selectedWork?.id == work.id { renderComments(for: work) }
                return
            }
            activeGeneration = generation
        } else {
            guard !aiInsightLoadingWorkIDs.contains(work.id) else { return }
            aiInsightTasks[work.id]?.cancel()
            aiInsightGenerations[work.id, default: 0] &+= 1
            activeGeneration = aiInsightGenerations[work.id, default: 0]
            aiInsightLoadingWorkIDs.insert(work.id)
            aiInsightErrorByWorkID[work.id] = nil
            if selectedWork?.id == work.id { renderComments(for: work) }
        }
        defer {
            if activeGeneration == aiInsightGenerations[work.id, default: 0] {
                aiInsightLoadingWorkIDs.remove(work.id)
                aiInsightTasks[work.id] = nil
            }
        }
        do {
            let insight = try await CommentInsightAIService.summarize(
                work: work,
                comments: comments,
                store: store,
                keyOverride: deepSeekKeyOverrideForTest,
                deepSeekTransport: deepSeekTransportForTest
            )
            guard activeGeneration == aiInsightGenerations[work.id, default: 0], !Task.isCancelled else { return }
            aiInsightByWorkID[work.id] = (stamp ?? "-", insight)
            aiInsightErrorByWorkID[work.id] = nil
        } catch is CancellationError {
            // Only the active generation may clear loading state and re-render.
        } catch {
            guard activeGeneration == aiInsightGenerations[work.id, default: 0], !Task.isCancelled else { return }
            aiInsightErrorByWorkID[work.id] = error.localizedDescription
        }
        guard activeGeneration == aiInsightGenerations[work.id, default: 0] else { return }
        aiInsightLoadingWorkIDs.remove(work.id)
        aiInsightTasks[work.id] = nil
        if selectedWork?.id == work.id { renderComments(for: work) }
    }

    @objc func fillAIInsightIntoImprovementsTapped() {
        guard let work = selectedWork,
              let stamped = WorkComments.loadStamped(root: store.appRoot, accountID: work.accountID, workID: work.workID),
              let entry = aiInsightByWorkID[work.id],
              entry.stamp == stamped.stamp else { return }
        fillAIInsightIntoImprovements(entry.insight)
    }

    func fillAIInsightIntoImprovements(_ insight: AICommentInsight) {
        var parts: [String] = []
        if !insight.nextImprovement.isEmpty {
            parts.append("【AI 评论洞察】" + insight.nextImprovement)
        }
        if !insight.topicIdeas.isEmpty {
            parts.append("下期选题参考：" + insight.topicIdeas.joined(separator: "；"))
        }
        let addition = parts.joined(separator: "\n")
        guard !addition.isEmpty else { return }
        let current = improvementsEditor.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.contains(addition) {
            improvementsEditor.text = current.isEmpty ? addition : current + "\n\n" + addition
        }
        notesChanged()
        _ = commitNotes()
        improvementsEditor.focus()
    }
}
