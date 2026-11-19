import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyInteractionFoundation(root: URL) -> String? {
        guard Motion.duration(Motion.reveal, reduceMotion: true) == 0 else { return "interaction-motion" }
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        store.createItem(title: "撤销测试", body: "原正文")
        guard let id = store.selectedID else { return "interaction-undo setup" }
        _ = store.scheduleRelease(itemID: id, platform: "小红书", scheduledAt: "2026-11-19T00:00:00Z")
        let original = deletionRecords(store, id: id)
        guard original.last != CanonicalJSON.encode([]) else { return "interaction-undo release setup" }
        let split = MainSplitViewController(store: store, persistLayout: false)
        _ = split.view
        split.deleteContent(id: id)
        guard split.deletionUndoManager.canUndo, !store.items.contains(where: { $0.id == id }) else { return "interaction-delete" }
        let second = WorkspaceStore(rootOverride: root)
        second.load()
        second.createItem(title: "删除后新增")
        let revision = second.snapshot.revision
        split.deletionUndoManager.undo()
        guard store.snapshot.revision == revision + 1, deletionRecords(store, id: id) == original,
              store.items.contains(where: { $0.title == "删除后新增" }), split.deletionUndoManager.canRedo else { return "interaction-undo" }
        split.deletionUndoManager.redo()
        guard !store.items.contains(where: { $0.id == id }), store.items.contains(where: { $0.title == "删除后新增" }) else { return "interaction-redo" }
        let delegate = AppDelegate(rootOverride: nil)
        delegate.installMainMenuForTesting()
        let commands = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        let required = ["n": "menuNewIdea", "N": "menuQuickCapture", "s": "menuSave", "f": "menuSearch",
                        "\u{8}": "menuDeleteItem", ",": "menuSettings"]
        for (key, action) in required {
            let modifiers: NSEvent.ModifierFlags = key == "N" ? [.command, .shift] : .command
            guard commands.contains(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == modifiers && $0.action.map(NSStringFromSelector) == action }) else {
                return "interaction-keyboard: \(action)"
            }
        }
        for mode in WorkspaceMode.allCases {
            guard commands.contains(where: { $0.tag == mode.rawValue && $0.keyEquivalent == "\(mode.rawValue + 1)" && $0.action.map(NSStringFromSelector) == "menuSwitchMode:" }) else {
                return "interaction-keyboard: \(mode.title)"
            }
        }
        return nil
    }

    @MainActor
    private static func deletionRecords(_ store: WorkspaceStore, id: String) -> [Data] {
        ["items", "episodes", "releases"].map { key in
            let rows = (store.rawState[key] as? [[String: Any]] ?? []).filter {
                key == "releases" ? ($0["episodeId"] as? String == id || $0["contentId"] as? String == id) : $0["id"] as? String == id
            }
            return CanonicalJSON.encode(rows)
        }
    }
}
