import AppKit

final class WritingFocusState {
    let collapsedPanes: [Bool]
    let toolbarWasVisible: Bool?
    var keyMonitor: Any?

    init(collapsedPanes: [Bool], toolbarWasVisible: Bool?) {
        self.collapsedPanes = collapsedPanes
        self.toolbarWasVisible = toolbarWasVisible
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }
}

extension MainSplitViewController {
    private var writingFocusPanes: [NSSplitViewItem] { [sidebarItem, listItem, inspectorItem] }

    func toggleWritingFocus() {
        if writingFocus != nil {
            exitWritingFocus()
            return
        }
        guard activeMode == .studio, store.selectedID != nil else { return }
        if detailController.studioView.seg.selectedSegment == 0 {
            enterWritingFocus()
        } else {
            afterSavingEdits { [weak self] in self?.enterWritingFocus() }
        }
    }

    private func enterWritingFocus() {
        guard writingFocus == nil, activeMode == .studio, store.selectedID != nil, let window = view.window else { return }
        let state = WritingFocusState(
            collapsedPanes: writingFocusPanes.map(\.isCollapsed),
            toolbarWasVisible: window.toolbar?.isVisible
        )
        writingFocus = state
        writingFocusPanes.forEach { $0.isCollapsed = true }
        window.toolbar?.isVisible = false
        detailController.setWritingFocus(true)
        state.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleWritingFocusEscape(event) == true ? nil : event
        }
    }

    func exitWritingFocus() {
        guard let state = writingFocus else { return }
        for (pane, collapsed) in zip(writingFocusPanes, state.collapsedPanes) {
            pane.isCollapsed = collapsed
        }
        if let visible = state.toolbarWasVisible { view.window?.toolbar?.isVisible = visible }
        detailController.setWritingFocus(false)
        writingFocus = nil
    }

    @discardableResult
    func handleWritingFocusEscape(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard event.keyCode == 53, modifiers.isEmpty, writingFocus != nil,
              let window = view.window, event.window === window, window.attachedSheet == nil else { return false }
        let studio = detailController.studioView
        guard !studio.scriptTextView.hasMarkedText(), !studio.pacePopover.isShown,
              !studio.saveDetailsPopover.isShown else { return false }
        exitWritingFocus()
        return true
    }
}
