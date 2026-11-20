import AppKit

extension MainSplitViewController {
    @discardableResult
    func flushAllPendingEdits() -> Bool {
        let selection = store.selectedID
        defer { if selection == nil || store.items.contains(where: { $0.id == selection }) { store.selectedID = selection } }
        return detailController.commitActiveEdits() && inspectorView.commitPendingEdits()
    }

    func resolveFailedEdits(_ completion: @escaping (Bool) -> Void) {
        guard !awaitingEditDecision else { completion(false); return }
        let message = store.errorMessage ?? "无法保存更改"
        let respond: (UnsavedDecision) -> Void = { [self] choice in
            awaitingEditDecision = false
            switch choice {
            case .retry:
                if flushAllPendingEdits() { completion(true) }
                else { resolveFailedEdits(completion) }
            case .discard:
                let itemID = store.selectedID
                detailController.discardPendingEdits(itemID: itemID)
                inspectorView.discardPendingEdits()
                startupDrafts.removeAll { draftItemID($0) == itemID && itemID != nil }
                if let itemID {
                    for (field, _) in StudioWorkspaceView.bufferedFields { store.clearDraftBuffer(key: "item:\(itemID):\(field)") }
                }
                store.errorMessage = nil
                completion(true)
            case .cancel:
                if !listItem.isCollapsed { listController.reload() }
                if !sidebarItem.isCollapsed { sidebarController.reload(activeMode: activeMode) }
                completion(false)
            }
        }
        awaitingEditDecision = true
        if let decideUnsavedEdits { respond(decideUnsavedEdits(message)); return }
        guard let window = view.window else { respond(.cancel); return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "有改动没有保存"
        alert.informativeText = message
        alert.addButton(withTitle: "重试").keyEquivalent = "\r"
        alert.addButton(withTitle: "放弃改动").hasDestructiveAction = true
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { result in
            respond(result == .alertFirstButtonReturn ? .retry : (result == .alertSecondButtonReturn ? .discard : .cancel))
        }
    }

    func afterSavingEdits(_ action: @escaping () -> Void) {
        guard !awaitingEditDecision else { return }
        if flushAllPendingEdits() { action() }
        else { resolveFailedEdits { if $0 { action() } } }
    }

    func selectItem(_ itemID: String?) {
        afterSavingEdits { [self] in
            store.selectedID = itemID
            if activeMode == .insights { detailController.setPostReviewDetail(true) }
            reloadAll()
            if pickingManualReviewItem, itemID != nil {
                pickingManualReviewItem = false
                detailController.focusManualReviewEntry()
            }
        }
    }

    func switchMode(_ mode: WorkspaceMode, itemID: String? = nil, showPostReviewDetail: Bool = false, browseReviewItems: Bool = false, completion: (() -> Void)? = nil) {
        afterSavingEdits { [self] in
            if let itemID { store.selectedID = itemID }
            showMode(mode, showPostReviewDetail: showPostReviewDetail, browseReviewItems: browseReviewItems)
            completion?()
        }
    }

    func showMode(_ mode: WorkspaceMode, showPostReviewDetail: Bool = false, browseReviewItems: Bool = false, restoringLayout: Bool = false) {
        pickingManualReviewItem = false
        if mode != .studio { exitWritingFocus() }
        activeMode = mode
        listController.workspaceMode = mode
        detailController.setPostReviewDetail(mode == .insights && showPostReviewDetail)
        if writingFocus != nil {
            reloadAll()
            return
        }
        var wantsList = AppFeatures.showsLegacyCreation && mode != .inbox && mode != .accounts && (mode != .insights || browseReviewItems)
        if !AppFeatures.showsLegacyCreation, !inspectorItem.isCollapsed { inspectorItem.isCollapsed = true }
        let windowW = view.window?.frame.width ?? view.bounds.width
        if wantsList, windowW > 0, windowW < 1280, !inspectorItem.isCollapsed {
            if restoringLayout { wantsList = false }
            else { inspectorItem.isCollapsed = true }
        }
        listItem.isCollapsed = !wantsList
        if wantsList && !listItem.isCollapsed && listController.view.frame.width < 264 {
            let sidebarW = max(172, splitViewItems.first?.viewController.view.frame.width ?? 192)
            let savedW = layoutDefaults.double(forKey: LayoutKey.listWidth)
            let desiredListW = savedW >= 264 ? min(340, savedW) : 272
            splitView.setPosition(sidebarW + desiredListW, ofDividerAt: 1)
        }
        reloadAll()
    }

    func scriptField(for key: String) -> (String, WritableKeyPath<ContentItem, String>)? {
        guard key.hasPrefix("item:"), let separator = key.lastIndex(of: ":"),
              separator > key.index(key.startIndex, offsetBy: "item:".count) else { return nil }
        let field = String(key[key.index(after: separator)...])
        guard let path = StudioWorkspaceView.bufferedFields.first(where: { $0.0 == field })?.1 else { return nil }
        return (String(key[key.index(key.startIndex, offsetBy: "item:".count)..<separator]), path)
    }

    private func draftItemID(_ draft: DraftBuffer) -> String? {
        if draft.key.hasPrefix("review-note:") { return String(draft.key.dropFirst("review-note:".count)) }
        if draft.key.hasPrefix("conflict:"), let separator = draft.key.lastIndex(of: ":") {
            return String(draft.key.dropFirst("conflict:".count).prefix(upTo: separator))
        }
        return scriptField(for: draft.key)?.0
    }

    func isRecoverableDraft(_ draft: DraftBuffer) -> Bool {
        guard !draft.text.isEmpty || scriptField(for: draft.key) != nil else { return false }
        if let id = draftItemID(draft) { return store.items.contains(where: { $0.id == id }) }
        return draft.key.hasPrefix("follower-note:")
    }

    func restoreStartupDrafts() {
        guard flushAllPendingEdits() else { reloadAll(); return }
        let selection = store.selectedID
        let persisted = Dictionary(store.pendingDraftBuffers().map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        startupDrafts.removeAll { persisted[$0.key] != $0 }
        let pending = startupDrafts.filter(isRecoverableDraft)
        var restored = Set<String>()
        for draft in pending.filter({ $0.key.hasPrefix("conflict:") }).sorted(by: { $0.savedAt < $1.savedAt }) {
            guard let id = draftItemID(draft), (try? store.recoverConflictingEdit(draft, itemID: id)) == true else {
                reloadAll()
                detailController.showSaveFailure(store.errorMessage ?? "未能恢复冲突草稿，草稿仍保留")
                return
            }
            restored.insert(draft.key)
        }
        let itemDrafts = Dictionary(grouping: pending.filter { scriptField(for: $0.key) != nil }) { draftItemID($0) ?? "" }
        for (itemID, drafts) in itemDrafts.sorted(by: { $0.key < $1.key }) {
            guard var item = store.items.first(where: { $0.id == itemID }) else { continue }
            for draft in drafts {
                if let (_, path) = scriptField(for: draft.key) { item[keyPath: path] = draft.text }
            }
            guard store.update(item: item, notifyObservers: false) else { break }
            for draft in drafts {
                store.clearDraftBuffer(key: draft.key)
                restored.insert(draft.key)
            }
        }
        for draft in pending where scriptField(for: draft.key) == nil && !draft.key.hasPrefix("conflict:") {
            detailController.restoreNoteDraft(draft)
            restored.insert(draft.key)
        }
        startupDrafts.removeAll { restored.contains($0.key) }
        store.selectedID = selection
        detailController.refreshStudioAfterRecovery()
        reloadAll()
        if !itemDrafts.isEmpty, let error = store.errorMessage { detailController.showSaveFailure(EditDrafts.saveFailureText(error)) }
        else if !itemDrafts.isEmpty, let warning = store.lastPersistWarning { detailController.showSaveWarning(warning) }
    }

    func confirmDiscardDrafts() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "丢弃后无法找回"
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "丢弃").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .alertSecondButtonReturn else { return }
            for draft in self.startupDrafts { self.store.clearDraftBuffer(key: draft.key) }
            self.startupDrafts.removeAll()
            self.reloadAll()
        }
    }
}
