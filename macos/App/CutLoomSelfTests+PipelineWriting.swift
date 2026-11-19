import AppKit

extension AppDelegate {
    @MainActor
    static func verifyPipelineWriting(root: URL) -> String? {
        _ = NSApplication.shared
        let key = StudioWorkspaceView.timeMarksDefaultsKey
        let initialPreference = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { UserDefaults.standard.set(initialPreference, forKey: key) }

        let body = "  A🙂\t口 播\n" + String(repeating: "字", count: 176)
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        store.createItem(title: "时间刻度测试", body: body)
        let split = MainSplitViewController(store: store, persistLayout: false)
        let window = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1360, height: 860))
        defer { split.exitWritingFocus(); window.close() }
        split.showMode(.studio)
        window.contentView?.layoutSubtreeIfNeeded()

        let studio = split.detailController.studioView
        let editor = studio.scriptTextView
        guard let timing = editor.timing, timing.characterCount == 180,
              timing.timeMarks.map(\.seconds) == [15, 30, 45],
              let hook = timing.hookRange else { return "F4: editor timing not loaded" }
        let text = body as NSString
        guard hook.location == 2,
              text.substring(with: hook).filter({ !$0.isWhitespace }).count == 20,
              editor.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: hook.location, effectiveRange: nil) is NSColor,
              editor.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: NSMaxRange(hook), effectiveRange: nil) == nil,
              editor.textStorage?.attribute(.backgroundColor, at: hook.location, effectiveRange: nil) == nil else {
            return "F4: hook highlight does not use the first 5 seconds as display-only text attributes"
        }
        for (index, mark) in timing.timeMarks.enumerated() {
            let prefix = text.substring(to: mark.characterOffset)
            guard prefix.filter({ !$0.isWhitespace }).count == (index + 1) * 60 - 1 else {
                return "F4: time mark does not align to its character"
            }
        }
        let fractional = ScriptTiming(text: String(repeating: "字", count: 44), wordsPerMinute: 150)
        guard fractional.hookRange?.length == 12, fractional.timeMarks.first?.characterOffset == 37,
              ScriptTiming(text: " \t\n", wordsPerMinute: 240).hookRange == nil else {
            return "F4: time marks must handle fractional character counts and whitespace"
        }
        guard studio.showsTimeMarks, editor.showsTimeMarks else { return "F4: time marks must default to on" }
        studio.toggleTimeMarks()
        guard !studio.showsTimeMarks, !editor.showsTimeMarks else { return "F4: time marks could not be hidden" }
        studio.toggleTimeMarks()
        guard studio.showsTimeMarks, editor.showsTimeMarks else { return "F4: time marks could not be restored" }

        let (_, compositionEditor) = StudioScriptTextView.makeEditor()
        compositionEditor.string = "输入法测试"
        compositionEditor.refreshTiming(wordsPerMinute: 240)
        compositionEditor.setMarkedText("正在组字", selectedRange: NSRange(location: 2, length: 0),
                                        replacementRange: NSRange(location: 0, length: 0))
        guard compositionEditor.hasMarkedText(), compositionEditor.refreshTiming(wordsPerMinute: 150) == nil,
              compositionEditor.timing?.characterCount == 5 else { return "F4: marked text recalculated timing" }
        var compositionEnded = false
        compositionEditor.onCompositionEnd = { compositionEnded = true }
        compositionEditor.unmarkText()
        guard compositionEnded, compositionEditor.refreshTiming(wordsPerMinute: 150)?.characterCount == 9 else {
            return "F4: timing did not refresh after IME composition"
        }

        let wasCollapsed = [split.sidebarItem.isCollapsed, split.listItem.isCollapsed, split.inspectorItem.isCollapsed]
        let toolbarWasVisible = window.toolbar?.isVisible
        split.toggleWritingFocus()
        guard split.writingFocus != nil, studio.isWritingFocused, studio.scriptHeader.isHidden,
              split.sidebarItem.isCollapsed, split.listItem.isCollapsed, split.inspectorItem.isCollapsed,
              window.toolbar?.isVisible == false, window.firstResponder === editor else { return "F4: writing focus layout" }
        editor.string += "续写"
        studio.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        guard let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ), split.handleWritingFocusEscape(escape),
           split.writingFocus == nil, !studio.isWritingFocused, !studio.scriptHeader.isHidden,
           [split.sidebarItem.isCollapsed, split.listItem.isCollapsed, split.inspectorItem.isCollapsed] == wasCollapsed,
           window.toolbar?.isVisible == toolbarWasVisible,
           editor.string == body + "续写", studio.commitScriptEdits(quiet: true),
           store.selectedItem?.body == body + "续写" else { return "F4: Escape must restore layout and retain text" }

        let (_, benchmarkEditor) = StudioScriptTextView.makeEditor()
        benchmarkEditor.string = String(repeating: "口播文字。", count: 1_000)
        benchmarkEditor.refreshTiming(wordsPerMinute: 240)
        let samples = (241...247).map { rate in
            let start = ProcessInfo.processInfo.systemUptime
            benchmarkEditor.refreshTiming(wordsPerMinute: rate)
            return (ProcessInfo.processInfo.systemUptime - start) * 1_000
        }.sorted()
        let median = samples[samples.count / 2]
        guard median < 8 else { return "F4: 5000-character timing took \(median) ms" }
        print(String(format: "F4: 5000-character editor timing median %.2f ms", median))
        return nil
    }
}
