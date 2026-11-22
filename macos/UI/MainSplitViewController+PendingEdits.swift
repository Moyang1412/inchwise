import AppKit

/// Notes still being typed (复盘's notes on their save timer, an account's follower note) are saved before the app
/// moves on; a save that fails asks whether to retry, drop them, or stay.
extension MainSplitViewController {
    @discardableResult
    func flushAllPendingEdits() -> Bool { detailController.commitActiveEdits() }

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
                detailController.discardPendingEdits()
                store.errorMessage = nil
                completion(true)
            case .cancel:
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

    func switchMode(_ mode: WorkspaceMode, completion: (() -> Void)? = nil) {
        afterSavingEdits { [self] in
            showMode(mode)
            completion?()
        }
    }

    func showMode(_ mode: WorkspaceMode) {
        activeMode = mode
        reloadAll()
    }

    /// Only an account's follower note is kept as a draft now (the old item drafts have no page to go back to).
    func isRecoverableDraft(_ draft: DraftBuffer) -> Bool {
        !draft.text.isEmpty && draft.key.hasPrefix("follower-note:")
    }

    func restoreStartupDrafts() {
        guard flushAllPendingEdits() else { reloadAll(); return }
        let persisted = Dictionary(store.pendingDraftBuffers().map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        startupDrafts.removeAll { persisted[$0.key] != $0 }
        for draft in startupDrafts.filter(isRecoverableDraft) { detailController.restoreNoteDraft(draft) }
        startupDrafts.removeAll(where: isRecoverableDraft)
        reloadAll()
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
            for draft in self.startupDrafts where self.isRecoverableDraft(draft) { self.store.clearDraftBuffer(key: draft.key) }
            self.startupDrafts.removeAll(where: self.isRecoverableDraft)
            self.reloadAll()
        }
    }
}
