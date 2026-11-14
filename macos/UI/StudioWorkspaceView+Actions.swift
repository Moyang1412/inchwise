import AppKit

extension StudioWorkspaceView: NSTextViewDelegate, NSTextFieldDelegate {
    func textDidChange(_ notification: Notification) {
        updatePacingReadout(for: scriptTextView.string, wpm: wpmSlider.integerValue)
        scheduleThrottledSave()
    }

    func textDidEndEditing(_ notification: Notification) {
        commitScriptEdits(force: false, quiet: false)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField else { return }
        if tf === mythField || tf === hookField {
            scheduleThrottledSave()
        } else if tf === pkgLabelField || tf === pkgTitleField || tf === pkgCoverField || tf === pkgHookField {
            packagingDirty = true
            packagingFieldEdited()
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField else { return }
        if tf === mythField || tf === hookField {
            commitScriptEdits(force: false, quiet: false)
        }
    }

    func scheduleThrottledSave() {
        cancelThrottledSave()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(600))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.cancelThrottledSave()
            if self.scriptTextView.hasMarkedText() {
                self.scheduleThrottledSave()
                return
            }
            self.commitScriptEdits(force: false, quiet: true)
        }
        scriptAutoSaveTimer = timer
        timer.resume()
    }

    func cancelThrottledSave() {
        scriptAutoSaveTimer?.cancel()
        scriptAutoSaveTimer = nil
    }

    func commitAllEdits() {
        commitScriptEdits(force: false, quiet: false)
        guard let targetID = lastLoadedItemID ?? store.selectedID,
              var item = store.items.first(where: { $0.id == targetID }) else { return }

        if packagingDirty {
            let lbl = pkgLabelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let ttl = pkgTitleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let cov = pkgCoverField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let hk = pkgHookField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let ratio = pkgRatioPopup.titleOfSelectedItem ?? "3:4"
            if !ttl.isEmpty || !cov.isEmpty || !hk.isEmpty {
                if lbl.isEmpty, let selIdx = item.packagingOptions.firstIndex(where: \.isSelected) {
                    if !ttl.isEmpty { item.packagingOptions[selIdx].title = ttl }
                    if !cov.isEmpty { item.packagingOptions[selIdx].coverText = cov }
                    if !hk.isEmpty { item.packagingOptions[selIdx].hookText = hk }
                    item.packagingOptions[selIdx].platformRatio = ratio
                    store.update(item: item)
                } else {
                    store.addPackagingOption(
                        itemID: targetID,
                        label: lbl.isEmpty ? "方案 \(item.packagingOptions.count + 1)" : lbl,
                        title: ttl.isEmpty ? item.title : ttl,
                        coverText: cov,
                        hookText: hk,
                        ratio: ratio
                    )
                    pkgLabelField.stringValue = ""
                    pkgTitleField.stringValue = ""
                    pkgCoverField.stringValue = ""
                    pkgHookField.stringValue = ""
                }
            }
            packagingDirty = false
        }

        let shotVisual = shotVisualField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let shotVoice = shotVoiceField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !shotVisual.isEmpty || !shotVoice.isEmpty {
            let secs = Int(shotSecField.stringValue) ?? 5
            store.addStoryboardShot(
                itemID: targetID,
                shotType: shotTypePopup.titleOfSelectedItem ?? "中景口播",
                visual: shotVisual,
                voice: shotVoice,
                seconds: secs,
                assetHint: shotAssetField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            shotVisualField.stringValue = ""
            shotVoiceField.stringValue = ""
            shotAssetField.stringValue = ""
        }
    }

    @objc func tabChanged() {
        commitAllEdits()
        showActiveTab()
        reload()
    }
    @objc func saveScriptTapped() { commitAllEdits(); reload() }
    @objc func wpmChanged() {
        updatePacingReadout(for: scriptTextView.string, wpm: wpmSlider.integerValue)
        scheduleThrottledSave()
    }

    @objc func generateLocalTapped() {
        commitScriptEdits()
        store.generateLocalDraft()
        onMutated?()
        reload()
    }

    @objc func uploadCoverForStudioTapped() {
        guard let item = store.selectedItem else { return }
        let panel = NSOpenPanel()
        panel.title = "上传视频封面图或从视频取帧"
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.setCoverImage(itemID: item.id, from: url)
            onMutated?()
            reload()
        }
    }

    @objc func syncCoverForStudioTapped() {
        guard let item = store.selectedItem else { return }
        store.syncRemoteCover(itemID: item.id) { [weak self] _ in
            self?.onMutated?()
            self?.reload()
        }
    }

    @objc func generateRemoteTapped() {
        commitScriptEdits()
        store.generateRemoteDraft()
        onMutated?()
        reload()
    }

    @objc func hookOptimizeTapped() {
        commitScriptEdits()
        store.generateHookVariant()
        onMutated?()
        reload()
    }

    @objc func runCreatorLintTapped() {
        commitScriptEdits()
        guard let item = store.selectedItem else { return }
        let res = NativeVerification.evaluateCreatorItem(item: item, store: store)
        updateQABadge(for: item)
        var lines: [String] = []
        if !res.errors.isEmpty {
            lines.append("• [阻塞] " + res.errors.joined(separator: "；"))
        }
        if !res.warnings.isEmpty {
            lines.append("• [建议] " + res.warnings.joined(separator: "；"))
        }
        if lines.isEmpty {
            qaBannerLabel.stringValue = "✓ 机器质检通过：5s 钩子长度、套话过滤、封面大字安全区与审片批注全部达标。"
            qaBanner.customBorderColor = ThemeTokens.brandBlue.withAlphaComponent(0.55)
        } else {
            qaBannerLabel.stringValue = lines.joined(separator: "\n")
            qaBanner.customBorderColor = (!res.errors.isEmpty ? ThemeTokens.brandCoral : NSColor.systemOrange).withAlphaComponent(0.65)
        }
        qaBanner.isHidden = false
        qaBanner.needsDisplay = true
    }

    @objc func dismissQABannerTapped() {
        qaBanner.isHidden = true
    }

    @objc func openTeleprompterTapped() {
        commitScriptEdits(force: false)
        guard let item = store.selectedItem else { return }
        TeleprompterWindowController.shared.present(
            title: item.title,
            script: scriptTextView.string,
            coreHook: hookField.stringValue,
            wpm: wpmSlider.integerValue
        )
    }

    @objc func showWorkshopMenuTapped(_ sender: NSButton) {
        let menu = NSMenu(title: "创作 Pattern 与导出")
        let entries: [(String, Selector)] = [
            ("生成 3 变体 5s 钩子 + CTR 标题矩阵 (hook_matrix_3x)", #selector(runHookMatrixPattern)),
            ("浓缩参考素材 / 省 Token 弹药卡 (Fabric extract_wisdom)", #selector(runExtractWisdomPattern)),
            ("按目标平台原生语境重写 (B站弹幕 / YouTube留存)", #selector(runPlatformNativePattern)),
        ]
        for (title, sel) in entries {
            let mi = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            mi.target = self
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let chItem = NSMenuItem(title: "复制 B站 / YouTube 简介章节时间轴", action: #selector(copyChaptersTapped), keyEquivalent: "")
        chItem.target = self
        let srtItem = NSMenuItem(title: "导出 .srt 字幕草稿…", action: #selector(exportSRTTapped), keyEquivalent: "")
        srtItem.target = self
        menu.addItem(chItem)
        menu.addItem(srtItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc func runHookMatrixPattern() {
        commitScriptEdits(force: false)
        _ = store.runCreatorPattern("hook_matrix_3x", preferRemote: true)
        onMutated?()
        reload()
    }

    @objc func runExtractWisdomPattern() {
        commitScriptEdits(force: false)
        _ = store.runCreatorPattern("extract_wisdom_broll", preferRemote: true)
        onMutated?()
        reload()
    }

    @objc func runPlatformNativePattern() {
        commitScriptEdits(force: false)
        _ = store.runCreatorPattern("platform_native_rewrite", preferRemote: true)
        onMutated?()
        reload()
    }

    @objc func copyChaptersTapped() {
        let chapters = ScriptTimelineExporter.exportChapters(script: scriptTextView.string, wpm: wpmSlider.integerValue)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(chapters, forType: .string)
        qaBannerLabel.stringValue = "✓ 已复制视频简介章节时间轴到剪贴板：\n\(chapters)"
        qaBanner.customBorderColor = ThemeTokens.brandBlue.withAlphaComponent(0.55)
        qaBanner.isHidden = false
        qaBanner.needsDisplay = true
    }

    @objc func exportSRTTapped() {
        let srt = ScriptTimelineExporter.exportSRT(script: scriptTextView.string, wpm: wpmSlider.integerValue)
        guard !srt.isEmpty else {
            qaBannerLabel.stringValue = "当前脚本正文为空，暂无可导出的口播字幕。"
            qaBanner.isHidden = false
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出按设定语速切分的 .srt 字幕草稿"
        let title = store.selectedItem?.title ?? "cutloom-script"
        panel.nameFieldStringValue = "\(title.prefix(24)).srt"
        if panel.runModal() == .OK, let url = panel.url {
            try? srt.write(to: url, atomically: true, encoding: .utf8)
            qaBannerLabel.stringValue = "✓ 已导出 .srt 字幕草稿：\(url.lastPathComponent)"
            qaBanner.customBorderColor = ThemeTokens.brandBlue.withAlphaComponent(0.55)
            qaBanner.isHidden = false
            qaBanner.needsDisplay = true
        }
    }

    @objc func packagingFieldEdited() {
        previewCanvas.ratio = pkgRatioPopup.titleOfSelectedItem ?? "3:4"
        previewCanvas.titleText = pkgTitleField.stringValue
        previewCanvas.coverText = pkgCoverField.stringValue
        previewCanvas.hookText = pkgHookField.stringValue
    }

    @objc func addPackagingTapped() {
        guard let item = store.selectedItem else { return }
        let label = pkgLabelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = pkgTitleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        store.addPackagingOption(
            itemID: item.id,
            label: label.isEmpty ? "方案 \(item.packagingOptions.count + 1)" : label,
            title: title.isEmpty ? item.title : title,
            coverText: pkgCoverField.stringValue,
            hookText: pkgHookField.stringValue,
            ratio: pkgRatioPopup.titleOfSelectedItem ?? "3:4"
        )
        pkgLabelField.stringValue = ""
        pkgTitleField.stringValue = ""
        pkgCoverField.stringValue = ""
        pkgHookField.stringValue = ""
        packagingDirty = false
        onMutated?()
        reload()
    }

    @objc func selectPackagingTapped(_ sender: NSButton) {
        guard let item = store.selectedItem, sender.tag < item.packagingOptions.count else { return }
        store.selectPackagingOption(itemID: item.id, optionID: item.packagingOptions[sender.tag].id)
        onMutated?()
        reload()
    }

    @objc func autoStoryboardTapped() {
        commitScriptEdits()
        guard let item = store.selectedItem else { return }
        store.generateStoryboardFromScript(itemID: item.id)
        onMutated?()
        reload()
    }

    @objc func addShotTapped() {
        guard let item = store.selectedItem else { return }
        let secs = Int(shotSecField.stringValue) ?? 5
        store.addStoryboardShot(
            itemID: item.id,
            shotType: shotTypePopup.titleOfSelectedItem ?? "中景口播",
            visual: shotVisualField.stringValue,
            voice: shotVoiceField.stringValue,
            seconds: secs,
            assetHint: shotAssetField.stringValue
        )
        shotVisualField.stringValue = ""
        shotVoiceField.stringValue = ""
        shotAssetField.stringValue = ""
        onMutated?()
        reload()
    }

    @objc func deleteShotTapped(_ sender: NSButton) {
        guard let item = store.selectedItem, sender.tag < item.storyboardShots.count else { return }
        store.removeStoryboardShot(itemID: item.id, shotID: item.storyboardShots[sender.tag].id)
        onMutated?()
        reload()
    }

    @objc func refreshDiffTapped() {
        let oldIdx = oldVerPopup.indexOfSelectedItem
        let newIdx = newVerPopup.indexOfSelectedItem
        guard oldIdx >= 0, oldIdx < cachedVersions.count, newIdx >= 0, newIdx < cachedVersions.count else {
            diffStatsLabel.stringValue = ""
            diffTextView.string = "暂无可对比的草稿历史版本。生成或编辑新版本后，这里会自动保留每版快照供逐行 Diff。"
            return
        }
        let lines = LineDiff.diff(old: cachedVersions[oldIdx].text, new: cachedVersions[newIdx].text)
        let adds = lines.filter { $0.kind == .added }.count
        let dels = lines.filter { $0.kind == .removed }.count
        diffStatsLabel.stringValue = "+\(adds) 行 / -\(dels) 行"
        diffTextView.textStorage?.setAttributedString(PanelUI.makeDiffAttributedString(old: cachedVersions[oldIdx].text, new: cachedVersions[newIdx].text))
    }

    @objc func adoptDiffVersionTapped() {
        let newIdx = newVerPopup.indexOfSelectedItem
        guard var item = store.selectedItem,
              newIdx >= 0, newIdx < cachedVersions.count else { return }
        let chosen = cachedVersions[newIdx]
        item.body = chosen.text
        store.update(item: item)
        scriptTextView.string = chosen.text
        store.statusMessage = "已采纳版本「\(chosen.label)」写入正文"
        onMutated?()
        reload()
    }

    func setItemControlsEnabled(_ enabled: Bool) {
        scriptTextView.isEditable = enabled
        [scriptTab, packagingTab, storyboardTab, diffTab].forEach { setControlsEnabled(in: $0, enabled: enabled) }
    }

    private func setControlsEnabled(in root: NSView, enabled: Bool) {
        for sub in root.subviews {
            if let ctrl = sub as? NSControl {
                ctrl.isEnabled = enabled
            }
            setControlsEnabled(in: sub, enabled: enabled)
        }
    }

    func clearForEmptySelection() {
        cancelThrottledSave()
        lastLoadedItemID = nil
        packagingDirty = false
        scriptTextView.string = ""
        mythField.stringValue = ""
        hookField.stringValue = ""
        wpmSlider.integerValue = 240
        pacingBadge.update(text: "00:00", tint: .secondaryLabelColor)
        pacingLabel.stringValue = "请先从左侧列表选择或新建一条内容"
        qaBadge.update(text: "未选", tint: .secondaryLabelColor)
        qaBanner.isHidden = true

        pkgLabelField.stringValue = ""
        pkgTitleField.stringValue = ""
        pkgCoverField.stringValue = ""
        pkgHookField.stringValue = ""
        previewCanvas.ratio = "3:4"
        previewCanvas.titleText = "未选中内容"
        previewCanvas.coverText = "请在左侧选择或新建条目"
        previewCanvas.hookText = ""
        previewCanvas.backgroundImage = nil
        pkgListStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "rectangle.portrait.on.rectangle.portrait", title: "未选中内容条目", subtitle: "从左侧队列选择或新建内容后可编辑包装与封面安全区。"), to: pkgListStack)

        shotVisualField.stringValue = ""
        shotVoiceField.stringValue = ""
        shotAssetField.stringValue = ""
        shotSecField.stringValue = ""
        shotSummaryBadge.update(text: "0 镜头 • 0s", tint: .secondaryLabelColor)
        shotStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "film.stack", title: "未选中内容条目", subtitle: "选中条目后可在这里拆分或手动增删分镜镜头。"), to: shotStack)

        cachedVersions = []
        oldVerPopup.removeAllItems()
        newVerPopup.removeAllItems()
        diffStatsLabel.stringValue = ""
        diffTextView.string = ""
        setItemControlsEnabled(false)
    }
}
