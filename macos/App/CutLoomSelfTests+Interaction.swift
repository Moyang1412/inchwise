import AppKit
import Foundation

extension AppDelegate {
    /// Reduce Motion zeroes reveal timings; deleting a platform is undoable and redoable from the window; the menus
    /// carry the keyboard shortcuts (⌘S, ⌘⌫, ⌘, and ⌘1–⌘4 for the pages).
    @MainActor
    static func verifyInteractionFoundation(root: URL) -> String? {
        guard Motion.duration(Motion.reveal, reduceMotion: true) == 0 else { return "interaction-motion" }
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        guard case .success(let account) = store.createAccount(brand: "撤销测试", platform: "抖音", displayName: "测试号") else {
            return "interaction-undo setup"
        }
        let split = MainSplitViewController(store: store, persistLayout: false)
        _ = split.view
        split.deleteAccount(id: account.id)
        guard split.deletionUndoManager.canUndo, store.account(byID: account.id) == nil else { return "interaction-delete" }
        split.deletionUndoManager.undo()
        guard store.account(byID: account.id) != nil, split.deletionUndoManager.canRedo else { return "interaction-undo" }
        split.deletionUndoManager.redo()
        guard store.account(byID: account.id) == nil else { return "interaction-redo" }

        let delegate = AppDelegate(rootOverride: nil)
        delegate.installMainMenuForTesting()
        let commands = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        let required = ["s": "menuSave", "\u{8}": "menuDeleteItem", ",": "menuSettings"]
        for (key, action) in required {
            guard commands.contains(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == .command && $0.action.map(NSStringFromSelector) == action }) else {
                return "interaction-keyboard: \(action)"
            }
        }
        for (offset, mode) in WorkspaceMode.allCases.enumerated() {
            guard commands.contains(where: { $0.tag == mode.rawValue && $0.keyEquivalent == "\(offset + 1)" && $0.action.map(NSStringFromSelector) == "menuSwitchMode:" }) else {
                return "interaction-keyboard: \(mode.title)"
            }
        }
        return nil
    }
}
