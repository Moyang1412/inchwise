import AppKit

extension StudioWorkspaceView {
    @discardableResult
    func commitScriptEdits(force: Bool = false, quiet: Bool = false) -> Bool {
        cancelThrottledSave()
        // Only flush once Studio has actually loaded an item; unmounted Studio has empty text controls.
        guard let targetID = lastLoadedItemID,
              var item = store.items.first(where: { $0.id == targetID }) else { return true }
        let newBody = scriptTextView.string
        let newMyth = mythField.stringValue
        let newHook = hookField.stringValue
        let newWpm = wpmSlider.integerValue
        if !force,
           item.body == newBody,
           item.audienceMyth == newMyth,
           item.coreHook == newHook,
           item.wordsPerMinute == newWpm {
            if scriptDirty {
                clearScriptDrafts(itemID: targetID)
                syncSaveStatus("已保存", color: .tertiaryLabelColor)
            }
            return true
        }
        bufferScriptEdits()
        item.body = newBody
        item.audienceMyth = newMyth
        item.coreHook = newHook
        item.wordsPerMinute = newWpm
        guard reportSave(store.update(item: item, notifyObservers: !quiet)) else {
            scriptDirty = true
            bufferScriptEdits()
            editDrafts.flush()
            return false
        }
        clearScriptDrafts(itemID: targetID)
        if !quiet {
            onMutated?()
        }
        return true
    }

    func clearScriptDrafts(itemID: String) {
        scriptDirty = false
        for (field, _) in Self.bufferedFields { editDrafts.clearIfEdited("item:\(itemID):\(field)") }
    }

    func bufferScriptEdits() {
        guard let targetID = lastLoadedItemID,
              let item = store.items.first(where: { $0.id == targetID }) else { return }
        for ((field, path), text) in zip(Self.bufferedFields, [scriptTextView.string, mythField.stringValue, hookField.stringValue]) {
            let key = "item:\(targetID):\(field)"
            if item[keyPath: path] == text { editDrafts.clearIfEdited(key) }
            else { editDrafts.schedule(key: key, text: text) }
        }
    }

    func discardPendingEdits() {
        discardingScriptEdits = true
        defer { discardingScriptEdits = false }
        window?.makeFirstResponder(nil)
        cancelThrottledSave()
        if let itemID = lastLoadedItemID { clearScriptDrafts(itemID: itemID) }
        lastLoadedItemID = nil
        syncSaveStatus("", color: .tertiaryLabelColor)
        reload()
    }
}
