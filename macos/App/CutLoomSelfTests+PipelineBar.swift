import AppKit

extension AppDelegate {
    @MainActor
    static func verifyPipelineBar(root: URL) -> String? {
        _ = NSApplication.shared
        let store = WorkspaceStore(rootOverride: root)
        store.createItem(title: "阶段条测试", body: "这段正文将在阶段切换后保留")
        guard let item = store.selectedItem else { return "F2 fixture item" }
        let split = MainSplitViewController(store: store, persistLayout: false)
        let window = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1250, height: 820))
        defer { window.close() }
        split.switchMode(.studio, itemID: item.id)
        let bar = split.detailController.pipelineBar
        guard !bar.isHidden, bar.currentStage == store.contentPipeline.stage(of: item) else { return "F2 visible stage matches F1" }

        let script = bar.stageButton(.script)
        guard window.makeFirstResponder(script),
              let arrow = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: "\u{f703}",
                                           charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124),
              let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: "\r",
                                           charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else {
            return "F2 keyboard event setup"
        }
        script.keyDown(with: arrow)
        let media = bar.stageButton(.media)
        guard window.firstResponder === media else { return "F2 arrow moves stage focus" }
        media.keyDown(with: enter)
        guard split.activeMode == .review, store.selectedID == item.id else { return "F2 Return opens the selected item's review" }
        bar.stageButton(.scheduled).performClick(nil)
        guard split.activeMode == .schedule, store.selectedID == item.id, !bar.isHidden else { return "F2 schedule keeps selection" }
        bar.stageButton(.published).performClick(nil)
        guard split.activeMode == .insights, split.detailController.showsPostReviewDetail, store.selectedID == item.id,
              bar.isHidden else { return "F2 published opens the selected item's recap" }
        return nil
    }
}
