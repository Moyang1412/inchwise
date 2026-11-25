import AppKit

/// Video Breakdown Studio detail column and download/local-file lifecycle actions for 对标.
extension BenchmarkWorkspaceView {
    func renderVideoDetail() {
        actionTargets.removeAll()
        guard let video = selectedVideo else {
            detailScroll.isHidden = true
            showEmptyDetail(
                title: "粘贴链接，开始拉片拆解",
                subtitle: "支持抖音、TikTok、B站、小红书、YouTube 和视频号。下载本地 MP4 后可倍速回看、按 ⌘T 记时间码、一键转写口播并生成 AI 结构拆解。"
            )
            loadedNoteVideoID = nil
            return
        }
        detailEmptyHost.isHidden = true
        detailScroll.isHidden = false

        let title = video.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? BenchmarkVideoListRow.fallbackTitle(for: video) : video.title
        detailTitleLabel.stringValue = title
        detailTitleLabel.toolTip = title

        detailMetaRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let logo = NSImageView(image: PlatformLogo.image(for: video.platform, size: 18))
        logo.imageScaling = .scaleNone
        logo.setContentHuggingPriority(.required, for: .horizontal)
        detailMetaRow.addArrangedSubview(logo)

        var parts = [video.platform]
        if !video.author.isEmpty { parts.append(video.author) }
        if let published = video.publishedAt { parts.append(PublishedWorkFormat.day(published) + " 发布") }
        let meta = PanelUI.makeInlineCaption(parts.joined(separator: " · "), size: 12, horizontalCompression: .defaultLow)
        meta.textColor = .secondaryLabelColor
        detailMetaRow.addArrangedSubview(meta)
        detailMetaRow.addArrangedSubview(NSView())

        let scheduleBtn = PanelUI.makePillButton(
            "转为排期选题",
            symbol: "calendar.badge.plus",
            target: self,
            action: #selector(convertToScheduleTapped),
            tint: BrandGlyphs.gradient(for: .schedule).1,
            style: .tinted
        )
        scheduleBtn.identifier = NSUserInterfaceItemIdentifier("benchmark.convert-to-schedule")
        scheduleBtn.toolTip = "将这条对标视频的拆解要点转为排期选题"
        detailMetaRow.addArrangedSubview(scheduleBtn)

        if let url = URL(string: video.sourceURL), ["https", "http"].contains(url.scheme ?? "") {
            let openTarget = ClosureTarget { _ in NSWorkspace.shared.open(url) }
            actionTargets.append(openTarget)
            let openBtn = PanelUI.makeInlineButton("在平台打开 ↗", target: openTarget, action: #selector(ClosureTarget.fire(_:)))
            detailMetaRow.addArrangedSubview(openBtn)
        }
        let deleteBtn = PanelUI.makeInlineButton("删除…", target: self, action: #selector(deleteSelectedVideoTapped))
        deleteBtn.contentTintColor = .systemRed
        detailMetaRow.addArrangedSubview(deleteBtn)

        let summary = video.summaryText.split(whereSeparator: \.isNewline).joined(separator: "  ")
        detailSummaryLabel.stringValue = summary
        detailSummaryLabel.isHidden = summary.isEmpty

        detailMetricsRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let metrics: [(String, Int?)] = [
            ("播放", video.views), ("赞", video.likes), ("评论", video.comments),
            ("收藏", video.collects), ("分享", video.shares),
        ]
        let nonEmpty = metrics.filter { $0.1 != nil }
        detailMetricsRow.isHidden = nonEmpty.isEmpty
        for (label, value) in nonEmpty {
            detailMetricsRow.addArrangedSubview(makeMetricTile(label, value: value))
        }

        videoStage.show(video: video, fileURL: store.benchmarkVideoFileURL(for: video), liveProgress: downloadProgressByID[video.id])
        renderStudySection(for: video)
    }

    func showEmptyDetail(title: String, subtitle: String) {
        detailEmptyHost.subviews.forEach { $0.removeFromSuperview() }
        detailEmptyHost.isHidden = false
        let empty = PanelUI.makeEmptyState(symbol: "film.stack", brand: .benchmarks, art: .review, title: title, subtitle: subtitle)
        PanelUI.pin(empty, inside: detailEmptyHost, insets: NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 24))
    }

    private func makeMetricTile(_ label: String, value: Int?) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: true, raised: true)
        let caption = PanelUI.makeInlineCaption(label, size: 11)
        caption.textColor = .secondaryLabelColor
        let number = NSTextField(labelWithString: value.map { PanelUI.formatMetricNumber($0, compact: true) } ?? "—")
        number.font = ThemeTokens.Typography.statistic
        number.textColor = .labelColor
        let stack = NSStackView(views: [caption, number])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        PanelUI.pin(stack, inside: card, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        return card
    }

    // MARK: Actions

    func setQuickStatus(_ text: String, tone: NSColor = .secondaryLabelColor) {
        quickStatusLabel.stringValue = text
        quickStatusLabel.textColor = tone
        let shown = !text.isEmpty
        if quickStatusLabel.isHidden == shown, window != nil {
            Motion.setRevealed(quickStatusLabel, shown: shown)
        } else {
            quickStatusLabel.isHidden = !shown
        }
    }

    @objc func quickAddTapped() {
        let raw = quickAddField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            setQuickStatus("请先粘贴一条视频分享链接", tone: .systemOrange)
            return
        }
        quickAddButton.isEnabled = false
        setQuickStatus("正在解析视频链接…")
        quickCollectTask?.cancel()
        quickCollectTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.quickAddButton.isEnabled = true }
            do {
                let collected = try await BenchmarkStudyService.collectWithPost(input: raw, store: self.store)
                self.quickAddField.stringValue = ""
                self.setQuickStatus("已收进拉片库，开始下载本地 MP4…", tone: .systemGreen)
                self.openVideo(collected.video.id)
                self.onMutated?()
                if !self.store.benchmarkVideoHasLocalFile(collected.video) {
                    self.startDownload(videoID: collected.video.id, prefetchedPost: collected.post)
                }
            } catch {
                self.setQuickStatus(error.localizedDescription, tone: .systemOrange)
            }
        }
    }

    func startDownload(videoID: String, prefetchedPost: TikHubClient.Post? = nil) {
        guard downloadTasks[videoID] == nil else { return }
        downloadProgressByID[videoID] = BenchmarkDownloadProgress(fraction: nil, stageText: "准备下载…")
        reload()
        downloadTasks[videoID] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.downloadTasks[videoID] = nil
                self.downloadProgressByID[videoID] = nil
            }
            do {
                _ = try await BenchmarkStudyService.download(videoID: videoID, store: self.store, progress: { [weak self] progress in
                    guard let self else { return }
                    self.downloadProgressByID[videoID] = progress
                    if let row = self.videoRows.first(where: { $0.video.id == videoID }) {
                        row.updateProgress(progress, hasLocalFile: false)
                    }
                    if self.selectedVideoID == videoID {
                        self.videoStage.updateLiveProgress(progress)
                    }
                }, prefetchedPost: prefetchedPost)
                self.setQuickStatus("")
                self.reload()
                self.onMutated?()
            } catch is CancellationError {
                self.reload()
            } catch {
                self.reload()
                self.onMutated?()
            }
        }
    }

    func cancelDownload(videoID: String) {
        downloadTasks[videoID]?.cancel()
    }

    func attachLocalVideo(videoID: String, url: URL) {
        do {
            _ = try store.attachLocalBenchmarkVideo(id: videoID, from: url)
            setQuickStatus("本地视频已导入拉片库 ✓", tone: .systemGreen)
            reload()
            onMutated?()
        } catch {
            setQuickStatus(error.localizedDescription, tone: .systemOrange)
        }
    }

    func confirmRemoveLocalVideo(videoID: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除本地视频文件以释放空间？"
        alert.informativeText = "仅删除已下载的 MP4 视频，你的拆解笔记、口播逐字稿和 AI 拆解会完整保留，之后可随时重新下载。"
        alert.addButton(withTitle: "取消")
        let remove = alert.addButton(withTitle: "删除本地视频")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            do {
                try self.store.removeBenchmarkVideoLocalFile(id: videoID)
                self.reload()
                self.onMutated?()
            } catch {
                self.setQuickStatus(error.localizedDescription, tone: .systemOrange)
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    @objc func deleteSelectedVideoTapped() {
        guard let video = selectedVideo else { return }
        let title = video.title.isEmpty ? BenchmarkVideoListRow.fallbackTitle(for: video) : video.title
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除对标视频「\(title)」？"
        alert.informativeText = "会一并删除本地视频文件、拆解笔记、口播逐字稿和 AI 拆解，此操作不可撤销。"
        alert.addButton(withTitle: "取消")
        let delete = alert.addButton(withTitle: "删除")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            self.downloadTasks[video.id]?.cancel()
            self.transcribeTasks[video.id]?.cancel()
            self.breakdownTasks[video.id]?.cancel()
            self.loadedNoteVideoID = nil
            do {
                try self.store.deleteBenchmarkVideo(id: video.id, deleteLocalFiles: true)
                self.selectedVideoID = nil
                self.reload()
                self.onMutated?()
            } catch {
                self.setQuickStatus(error.localizedDescription, tone: .systemOrange)
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    @objc func convertToScheduleTapped() {
        guard let video = selectedVideo else { return }
        onConvertToSchedule?(video)
    }

    static func schedulePrefill(for video: BenchmarkVideo) -> PublishScheduleSheet.Prefill {
        let rawTitle = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? BenchmarkVideoListRow.fallbackTitle(for: video) : rawTitle
        var sections: [String] = []
        let notes = video.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            sections.append("【拉片笔记】\n" + String(notes.prefix(800)))
        }
        let breakdown = video.aiBreakdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if !breakdown.isEmpty {
            sections.append("【AI 结构拆解】\n" + String(breakdown.prefix(800)))
        }
        let url = video.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty {
            sections.append("参考对标：" + url)
        }
        return PublishScheduleSheet.Prefill(
            title: title,
            platforms: [PanelUI.displayPlatformName(video.platform)],
            notes: sections.joined(separator: "\n\n"),
            benchmarkVideoID: video.id
        )
    }
}
