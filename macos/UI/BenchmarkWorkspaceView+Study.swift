import AppKit

/// Study tabs under the 对标 player: 拆解笔记 (with clickable [mm:ss] timestamp chips and ⌘T insertion),
/// 口播逐字稿 (one-click FFmpeg + DeepSeek ASR), and AI 结构拆解 (DeepSeek 5-module breakdown).
extension BenchmarkWorkspaceView {
    func buildStudyPanels() {
        // 1. Notes panel
        timestampChipsHost.orientation = .horizontal
        timestampChipsHost.alignment = .centerY
        timestampChipsHost.spacing = 8
        timestampChipsHost.distribution = .gravityAreas
        timestampChipsHost.detachesHiddenViews = true
        timestampChipsHost.setClippingResistancePriority(.defaultLow, for: .horizontal)
        timestampChipsHost.setHuggingPriority(.defaultLow, for: .horizontal)
        timestampChipsHost.isHidden = true

        notesEditor.onChange = { [weak self] in self?.notesChanged() }
        notesEditor.onEndEditing = { [weak self] in _ = self?.commitNotes() }

        notesPanel.orientation = .vertical
        notesPanel.alignment = .leading
        notesPanel.spacing = 8
        notesPanel.detachesHiddenViews = true
        PanelUI.addFullWidthRow(timestampChipsHost, to: notesPanel)
        PanelUI.addFullWidthRow(notesEditor, to: notesPanel)

        // 2. Transcript panel
        let accent = BrandGlyphs.gradient(for: .benchmarks).0
        let transcribeBtn = PanelUI.makePillButton("提取口播逐字稿", symbol: "waveform", target: self, action: #selector(transcribeTapped),
                                                   tint: accent, style: .tinted)
        transcribeBtn.identifier = NSUserInterfaceItemIdentifier("benchmark.transcribe")
        let copyTranscriptBtn = PanelUI.makePillButton("复制", symbol: "doc.on.doc", target: self, action: #selector(copyTranscriptTapped),
                                                       tint: .secondaryLabelColor, style: .quiet)
        copyTranscriptBtn.identifier = NSUserInterfaceItemIdentifier("benchmark.copy-transcript")
        let appendTranscriptBtn = PanelUI.makeInlineButton("写入笔记", target: self, action: #selector(appendTranscriptToNotesTapped))
        transcriptActionRow.orientation = .horizontal
        transcriptActionRow.alignment = .centerY
        transcriptActionRow.spacing = 8
        [transcribeBtn, transcriptStatusLabel, NSView(), copyTranscriptBtn, appendTranscriptBtn].forEach(transcriptActionRow.addArrangedSubview)
        transcriptStatusLabel.textColor = .secondaryLabelColor

        transcriptTextView.isEditable = false
        transcriptTextView.isSelectable = true
        transcriptTextView.setAccessibilityLabel("口播逐字稿内容")
        let transcriptBox = makeReadOnlyTextContainer(scroll: transcriptScroll, minHeight: 210)
        transcriptPanel.orientation = .vertical
        transcriptPanel.alignment = .leading
        transcriptPanel.spacing = 8
        PanelUI.addFullWidthRow(transcriptActionRow, to: transcriptPanel)
        PanelUI.addFullWidthRow(transcriptBox, to: transcriptPanel)

        // 3. AI Breakdown panel
        let analyzeBtn = PanelUI.makePillButton("AI 拆解结构", symbol: "sparkles", target: self, action: #selector(analyzeBreakdownTapped),
                                                tint: accent, style: .tinted)
        analyzeBtn.identifier = NSUserInterfaceItemIdentifier("benchmark.analyze")
        let copyBreakdownBtn = PanelUI.makePillButton("复制", symbol: "doc.on.doc", target: self, action: #selector(copyBreakdownTapped),
                                                      tint: .secondaryLabelColor, style: .quiet)
        copyBreakdownBtn.identifier = NSUserInterfaceItemIdentifier("benchmark.copy-breakdown")
        let appendBreakdownBtn = PanelUI.makeInlineButton("写入笔记", target: self, action: #selector(appendBreakdownToNotesTapped))
        breakdownActionRow.orientation = .horizontal
        breakdownActionRow.alignment = .centerY
        breakdownActionRow.spacing = 8
        [analyzeBtn, breakdownStatusLabel, NSView(), copyBreakdownBtn, appendBreakdownBtn].forEach(breakdownActionRow.addArrangedSubview)
        breakdownStatusLabel.textColor = .secondaryLabelColor

        breakdownTextView.isEditable = false
        breakdownTextView.isSelectable = true
        breakdownTextView.setAccessibilityLabel("AI 结构拆解内容")
        let breakdownBox = makeReadOnlyTextContainer(scroll: breakdownScroll, minHeight: 210)
        breakdownPanel.orientation = .vertical
        breakdownPanel.alignment = .leading
        breakdownPanel.spacing = 8
        PanelUI.addFullWidthRow(breakdownActionRow, to: breakdownPanel)
        PanelUI.addFullWidthRow(breakdownBox, to: breakdownPanel)

        for panel in [notesPanel, transcriptPanel, breakdownPanel] {
            PanelUI.addFullWidthRow(panel, to: studyContentHost)
        }
        applyActiveStudyTab(animated: false)
    }

    private func makeReadOnlyTextContainer(scroll: NSScrollView, minHeight: CGFloat) -> NSView {
        let box = ThemedLayerView()
        box.dynamicBackgroundProvider = { .textBackgroundColor }
        box.dynamicBorderProvider = { ThemeTokens.hairlineBorder }
        box.borderWidthValue = 1
        box.cornerRadiusValue = 8
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(scroll)
        NSLayoutConstraint.activate([
            box.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight),
            scroll.topAnchor.constraint(equalTo: box.topAnchor, constant: 1),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -1),
            scroll.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -1),
        ])
        return box
    }

    func renderStudySection(for video: BenchmarkVideo) {
        // Sync notes editor without clobbering unsaved edits on the same video.
        if loadedNoteVideoID != video.id || (!hasUnsavedNotes && video.notes != noteBaseline) {
            saveTimer?.cancel()
            loadedNoteVideoID = video.id
            noteBaseline = video.notes
            if notesEditor.text != video.notes { notesEditor.text = video.notes }
            setSavedStatus(video.notes.isEmpty ? "" : "上次保存 " + AccountWorksSection.relative(video.updatedAt))
        }
        renderTimestampChips(from: notesEditor.text)

        let hasLocal = store.benchmarkVideoHasLocalFile(video)
        let transcribing = transcribeTasks[video.id] != nil
        if let btn = transcriptActionRow.arrangedSubviews.first(where: { $0.identifier?.rawValue == "benchmark.transcribe" }) as? PillButton {
            btn.title = transcribing ? "正在提取…" : (video.transcript.isEmpty ? "提取口播逐字稿" : "重新提取口播")
            btn.isEnabled = !transcribing && hasLocal
            btn.toolTip = hasLocal ? "通过 FFmpeg 提取音轨并调用 DeepSeek ASR 转写" : "请先下载或导入本地视频"
        }
        if let status = transcribeStatusByID[video.id], !status.isEmpty {
            transcriptStatusLabel.stringValue = status
        } else if !hasLocal && video.transcript.isEmpty {
            transcriptStatusLabel.stringValue = "下载或导入本地视频后可一键提取口播"
        } else {
            transcriptStatusLabel.stringValue = video.transcript.isEmpty ? "" : "共 \(video.transcript.count) 字"
        }
        transcriptTextView.string = video.transcript.isEmpty
            ? "还没有口播逐字稿。\n\n下载或导入本地视频后，点上方「提取口播逐字稿」即可自动提取整条视频的口播文案。"
            : video.transcript
        transcriptTextView.textColor = video.transcript.isEmpty ? .secondaryLabelColor : .labelColor

        let analyzing = breakdownTasks[video.id] != nil
        if let btn = breakdownActionRow.arrangedSubviews.first(where: { $0.identifier?.rawValue == "benchmark.analyze" }) as? PillButton {
            btn.title = analyzing ? "AI 拆解中…" : (video.aiBreakdown.isEmpty ? "AI 拆解结构" : "重新生成拆解")
            btn.isEnabled = !analyzing
        }
        if let status = breakdownStatusByID[video.id], !status.isEmpty {
            breakdownStatusLabel.stringValue = status
        } else {
            breakdownStatusLabel.stringValue = video.transcript.isEmpty
                ? "未转写口播，将基于标题与简介拆解"
                : "将结合口播逐字稿与作品信息拆解"
        }
        breakdownTextView.string = video.aiBreakdown.isEmpty
            ? "还没有 AI 结构拆解。\n\n点上方「AI 拆解结构」，自动输出：前 3 秒钩子、内容结构脉络、情绪转折、互动转化设计与 3 条可迁移动作。"
            : video.aiBreakdown
        breakdownTextView.textColor = video.aiBreakdown.isEmpty ? .secondaryLabelColor : .labelColor

        studyTabControl.setLabel(video.transcript.isEmpty ? "口播逐字稿" : "口播逐字稿 ✓", forSegment: 1)
        studyTabControl.setLabel(video.aiBreakdown.isEmpty ? "AI 结构拆解" : "AI 结构拆解 ✓", forSegment: 2)
        applyActiveStudyTab(animated: false)
    }

    func selectStudyTab(_ tab: StudyTab, animated: Bool = true) {
        activeStudyTab = tab
        studyTabControl.selectedSegment = tab.rawValue
        applyActiveStudyTab(animated: animated)
    }

    private func applyActiveStudyTab(animated: Bool) {
        if animated, window != nil { Motion.crossfade(studyContentHost, duration: Motion.quick, key: "benchmark.studyTab") }
        notesPanel.isHidden = activeStudyTab != .notes
        transcriptPanel.isHidden = activeStudyTab != .transcript
        breakdownPanel.isHidden = activeStudyTab != .breakdown
    }

    @objc func studyTabChanged() {
        let next = StudyTab(rawValue: studyTabControl.selectedSegment) ?? .notes
        selectStudyTab(next, animated: true)
    }

    // MARK: Timestamps & ⌘T

    func renderTimestampChips(from text: String) {
        chipTargets.removeAll()
        timestampChipsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let stamps = BenchmarkTimestamp.extract(from: text)
        guard !stamps.isEmpty else {
            timestampChipsHost.isHidden = true
            return
        }
        timestampChipsHost.isHidden = false
        let caption = PanelUI.makeInlineCaption("跳转时间码：", size: 11)
        caption.textColor = .tertiaryLabelColor
        timestampChipsHost.addView(caption, in: .leading)
        let accent = BrandGlyphs.gradient(for: .benchmarks).0
        for (index, stamp) in stamps.prefix(8).enumerated() {
            let text = stamp.snippet.isEmpty ? "▶ \(stamp.label)" : "▶ \(stamp.label) \(String(stamp.snippet.prefix(6)))"
            let chip = PillBadgeView(text: text, tint: accent, textColor: accent)
            chip.toolTip = "跳转到 \(stamp.label)\(stamp.snippet.isEmpty ? "" : " · \(stamp.snippet)")"
            chip.setAccessibilityRole(.button)
            chip.setAccessibilityLabel("跳转到 \(stamp.label)")
            chip.onActivate = { [weak self, weak chip] in
                if let chip { Motion.pop(chip, from: 0.92) }
                self?.videoStage.seek(to: Double(stamp.seconds), play: true)
            }
            timestampChipsHost.addView(chip, in: .leading)
            timestampChipsHost.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: Float(450 - index * 10)), for: chip)
        }
    }

    var timestampChipCountForTest: Int {
        timestampChipsHost.arrangedSubviews.compactMap { $0 as? PillBadgeView }.count
    }

    func insertTimestampIntoNotes(seconds: Double) {
        guard selectedVideo != nil else { return }
        if activeStudyTab != .notes { selectStudyTab(.notes, animated: true) }
        let token = BenchmarkTimestamp.format(seconds: seconds) + " "
        let current = notesEditor.text
        let prefix: String
        if current.isEmpty || current.hasSuffix("\n") { prefix = current }
        else { prefix = current + "\n" }
        let updated = prefix + token
        notesEditor.text = updated
        notesEditor.focus()
        notesChanged()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "t",
           !isHiddenOrHasHiddenAncestor, activeSidebarTab == .videos, selectedVideo != nil {
            videoStage.flashStampFeedback()
            insertTimestampIntoNotes(seconds: videoStage.currentTimeSeconds)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Notes Auto-Save

    var hasUnsavedNotes: Bool { loadedNoteVideoID != nil && notesEditor.text != noteBaseline }

    func notesChanged() {
        renderTimestampChips(from: notesEditor.text)
        setSavedStatus("正在输入…")
        saveTimer?.cancel()
        saveTimer = PanelUI.feedbackTimer(after: .milliseconds(800)) { [weak self] in _ = self?.commitNotes() }
    }

    @discardableResult
    func commitNotes() -> Bool {
        saveTimer?.cancel()
        saveTimer = nil
        guard let videoID = loadedNoteVideoID else { return true }
        let text = notesEditor.text
        guard hasUnsavedNotes else {
            if savedLabel.stringValue == "正在输入…" { setSavedStatus("已保存 ✓", tone: .secondaryLabelColor, animated: true) }
            return true
        }
        do {
            _ = try store.updateBenchmarkVideo(id: videoID) { $0.notes = text }
            noteBaseline = text
            setSavedStatus("已保存 ✓", tone: .systemGreen, animated: true)
            if let video = store.benchmarkVideo(id: videoID),
               let row = videoRows.first(where: { $0.video.id == videoID }) {
                row.updateProgress(downloadProgressByID[videoID], hasLocalFile: store.benchmarkVideoHasLocalFile(video))
            }
            return true
        } catch {
            setSavedStatus("没有保存成功，内容还在这里", tone: .systemOrange, animated: true)
            return false
        }
    }

    func discardPendingNotes() {
        saveTimer?.cancel()
        saveTimer = nil
        guard let videoID = loadedNoteVideoID, let video = store.benchmarkVideo(id: videoID) else { return }
        noteBaseline = video.notes
        notesEditor.text = video.notes
        renderTimestampChips(from: video.notes)
    }

    func setSavedStatus(_ text: String, tone: NSColor = .tertiaryLabelColor, animated: Bool = false) {
        if animated, window != nil, savedLabel.stringValue != text {
            Motion.crossfade(savedLabel, duration: Motion.quick, key: "benchmark.saved")
        }
        savedLabel.stringValue = text
        savedLabel.textColor = tone
    }

    // MARK: Transcription & AI Breakdown Actions

    @objc private func transcribeTapped() {
        guard let videoID = selectedVideoID, transcribeTasks[videoID] == nil else { return }
        transcribeStatusByID[videoID] = "准备提取音轨…"
        if let video = store.benchmarkVideo(id: videoID) { renderStudySection(for: video) }
        transcribeTasks[videoID] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.transcribeTasks[videoID] = nil }
            do {
                _ = try await BenchmarkStudyService.transcribe(videoID: videoID, store: self.store) { @MainActor [weak self] done, total in
                    guard let self else { return }
                    self.transcribeStatusByID[videoID] = "正在识别第 \(done) 段（共 \(total) 段）…"
                    if self.selectedVideoID == videoID, let video = self.store.benchmarkVideo(id: videoID) {
                        self.renderStudySection(for: video)
                    }
                }
                self.transcribeStatusByID[videoID] = "口播提取完成 ✓"
                if self.selectedVideoID == videoID, let video = self.store.benchmarkVideo(id: videoID) {
                    self.renderStudySection(for: video)
                }
                self.onMutated?()
            } catch is CancellationError {
                self.transcribeStatusByID[videoID] = nil
            } catch {
                self.transcribeStatusByID[videoID] = error.localizedDescription
                if self.selectedVideoID == videoID, let video = self.store.benchmarkVideo(id: videoID) {
                    self.renderStudySection(for: video)
                }
            }
        }
    }

    @objc private func analyzeBreakdownTapped() {
        guard let videoID = selectedVideoID, breakdownTasks[videoID] == nil else { return }
        breakdownStatusByID[videoID] = "DeepSeek 正在拆解结构…"
        if let video = store.benchmarkVideo(id: videoID) { renderStudySection(for: video) }
        breakdownTasks[videoID] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.breakdownTasks[videoID] = nil }
            do {
                _ = try await BenchmarkStudyService.analyzeStructure(videoID: videoID, store: self.store)
                self.breakdownStatusByID[videoID] = "AI 结构拆解已生成 ✓"
                if self.selectedVideoID == videoID, let video = self.store.benchmarkVideo(id: videoID) {
                    self.renderStudySection(for: video)
                }
                self.onMutated?()
            } catch is CancellationError {
                self.breakdownStatusByID[videoID] = nil
            } catch {
                self.breakdownStatusByID[videoID] = error.localizedDescription
                if self.selectedVideoID == videoID, let video = self.store.benchmarkVideo(id: videoID) {
                    self.renderStudySection(for: video)
                }
            }
        }
    }

    @objc private func copyTranscriptTapped(_ sender: NSButton) {
        guard let text = selectedVideo?.transcript, !text.isEmpty else { return }
        copyToPasteboard(text, button: sender)
    }

    @objc private func copyBreakdownTapped(_ sender: NSButton) {
        guard let text = selectedVideo?.aiBreakdown, !text.isEmpty else { return }
        copyToPasteboard(text, button: sender)
    }

    private func copyToPasteboard(_ text: String, button: NSButton) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        let original = button.title
        button.title = "已复制 ✓"
        Motion.pop(button, from: 0.92)
        let timer = PanelUI.feedbackTimer(after: .milliseconds(1400)) { [weak button] in
            button?.title = original
        }
        objc_setAssociatedObject(button, "copyTimer", timer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    @objc private func appendTranscriptToNotesTapped() {
        guard let text = selectedVideo?.transcript, !text.isEmpty else { return }
        appendSectionToNotes(heading: "口播逐字稿", body: text)
    }

    @objc private func appendBreakdownToNotesTapped() {
        guard let text = selectedVideo?.aiBreakdown, !text.isEmpty else { return }
        appendSectionToNotes(heading: "AI 结构拆解", body: text)
    }

    private func appendSectionToNotes(heading: String, body: String) {
        let block = "【\(heading)】\n\(body)"
        let current = notesEditor.text.trimmingCharacters(in: .whitespacesAndNewlines)
        notesEditor.text = current.isEmpty ? block : current + "\n\n" + block
        selectStudyTab(.notes, animated: true)
        notesChanged()
        _ = commitNotes()
    }
}
