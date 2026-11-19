import AppKit

/// Undoable account deletion: the tombstone lives on the window's deletion undo stack, like items.
extension MainSplitViewController {
    func wireAccountDeletion() {
        detailController.accountsView.onDeleteAccount = { [weak self] id in self?.deleteAccount(id: id) }
        detailController.accountsView.onDeleteBrand = { [weak self] ids in self?.deleteAccounts(ids: ids) }
    }

    /// A whole 账号: every platform row goes, and one ⌘Z brings them all back (restored in reverse order).
    func deleteAccounts(ids: [String]) {
        let tombstones = ids.compactMap { store.deleteAccountForUndo(id: $0) }
        guard !tombstones.isEmpty else { return }
        registerBrandRestore(tombstones)
        reloadAll()
    }

    private func registerBrandRestore(_ tombstones: [DeletedAccountTombstone]) {
        deletionUndoManager.registerUndo(withTarget: self) { controller in
            let restored = tombstones.reversed().filter { controller.store.restoreDeletedAccount($0) }
            guard !restored.isEmpty else { return }
            controller.store.selectedAccountID = tombstones.first?.id
            controller.deletionUndoManager.registerUndo(withTarget: controller) { controller in
                controller.deleteAccounts(ids: tombstones.map(\.id))
            }
            controller.deletionUndoManager.setActionName("删除账号")
            controller.reloadAll()
        }
        deletionUndoManager.setActionName("删除账号")
    }

    func deleteAccount(id: String) {
        guard let tombstone = store.deleteAccountForUndo(id: id) else { return }
        registerAccountRestore(tombstone)
        reloadAll()
    }

    private func registerAccountRestore(_ tombstone: DeletedAccountTombstone) {
        deletionUndoManager.registerUndo(withTarget: self) { controller in
            guard controller.store.restoreDeletedAccount(tombstone) else { return }
            controller.store.selectedAccountID = tombstone.id
            controller.deletionUndoManager.registerUndo(withTarget: controller) { controller in
                guard let again = controller.store.deleteAccountForUndo(id: tombstone.id) else { return }
                controller.registerAccountRestore(again)
                controller.reloadAll()
            }
            controller.deletionUndoManager.setActionName("删除账号")
            controller.reloadAll()
        }
        deletionUndoManager.setActionName("删除账号")
    }
}
