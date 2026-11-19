import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func checkNoLostWorkUI(root: URL) throws {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw NSError(domain: "NoLostWorkUI", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        }
        func firstView<View: NSView>(_ type: View.Type, in root: NSView) -> View? {
            (root as? View) ?? root.subviews.lazy.compactMap { firstView(type, in: $0) }.first
        }

        let files = FileManager.default
        let store = WorkspaceStore(rootOverride: root)
        store.createItem(title: "First fixture", body: "First body")
        store.createItem(title: "Second fixture", body: "Second body")
        guard let original = store.items.last, let destination = store.items.first, original.id != destination.id else {
            throw NSError(domain: "NoLostWorkUI fixtures", code: 1)
        }
        store.selectedID = original.id
        let split = MainSplitViewController(store: store, persistLayout: false)
        _ = split.view
        split.switchMode(.studio)
        let studio = split.detailController.studioView
        let bufferKey = "item:\(original.id):body"
        studio.scriptTextView.string = "Uncommitted script"
        studio.textDidChange(Notification(name: NSText.didChangeNotification, object: studio.scriptTextView))
        try require(waitUntil {
            store.pendingDraftBuffers().contains { $0.key == bufferKey && $0.text == "Uncommitted script" }
        }, "Studio did not buffer changed text")

        do {
            try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
            let before = try Data(contentsOf: store.stateURL)
            let revision = store.snapshot.revision
            let status = store.statusMessage
            try require(!store.addReviewNote(itemID: original.id, timecodeSeconds: 0, category: "画面", note: "Denied note"), "denied note claimed success")
            try require(store.selectedID == original.id && store.statusMessage == status && store.snapshot.revision == revision && store.selectedItem?.reviewNotes.isEmpty == true, "denied note changed selection, success status or persisted state")
            try require(try Data(contentsOf: store.stateURL) == before, "denied note changed disk state")

            var decisions = 0
            split.decideUnsavedEdits = { _ in decisions += 1; return .cancel }
            split.selectItem(destination.id)
            try require(decisions == 1 && store.selectedID == original.id, "Cancel did not preserve the non-first selection")
            split.reloadAll()
            try require(studio.scriptTextView.string == "Uncommitted script" && studio.statusHintLabel.stringValue.contains("未保存") && !studio.statusHintLabel.stringValue.contains("已保存") && studio.statusHintLabel.textColor == .systemRed, "failed Studio save lost text or showed success")
            try require(store.pendingDraftBuffers().contains(where: { $0.key == bufferKey }), "Cancel cleared the draft")
            split.switchMode(.inbox)
            try require(decisions == 2 && !studio.isHidden, "Cancel did not preserve the active workspace")
            split.decideUnsavedEdits = { _ in .discard }
            split.selectItem(destination.id)
            try require(store.selectedID == destination.id && studio.scriptTextView.string == destination.body && store.pendingDraftBuffers().isEmpty, "Discard did not clear the draft and finish switching")
        }

        store.selectedID = "missing-item"
        store.reloadFromDiskAfterFailure()
        try require(store.selectedID == store.items.first?.id, "rollback did not fall back when the selection was missing")
        try require(store.addReviewNote(itemID: original.id, timecodeSeconds: 0, category: "画面", note: "Saved note") && store.statusMessage == "已添加审片批注", "saved note did not report success")
        try store.writeDraftBuffer(key: bufferKey, text: "Recovered body")
        try store.writeDraftBuffer(key: "item:\(original.id):coreHook", text: original.coreHook)
        try store.writeDraftBuffer(key: "item:deleted:body", text: "Orphan")
        try store.writeDraftBuffer(key: "review-note:\(original.id)", text: "Recovered review")
        try store.writeDraftBuffer(key: "follower-note:", text: "Recovered follower note")
        let reopened = WorkspaceStore(rootOverride: root)
        let recoveredSplit = MainSplitViewController(store: reopened, persistLayout: false)
        _ = recoveredSplit.view
        try require(recoveredSplit.draftBannerText == "发现 3 处上次没保存的文字", "draft banner included an orphan or a persisted value")
        do {
            try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
            recoveredSplit.restoreStartupDrafts()
            try require(recoveredSplit.draftBannerText == "发现 1 处上次没保存的文字" && reopened.pendingDraftBuffers().contains(where: { $0.key == bufferKey }), "failed recovery hid or dropped the unsaved body")
        }
        recoveredSplit.restoreStartupDrafts()
        try require(recoveredSplit.draftBannerText == nil && reopened.items.first(where: { $0.id == original.id })?.body == "Recovered body", "recovery did not save the body and hide the banner")
        try require(!reopened.pendingDraftBuffers().contains(where: { $0.key == bufferKey }), "saved recovery did not clear the body buffer")
        recoveredSplit.switchMode(.review, itemID: original.id)
        if let review = firstView(MediaReviewWorkspaceView.self, in: recoveredSplit.detailController.view) {
            try require(review.noteField.stringValue == "Recovered review", "review draft did not load into its composer")
            review.addNoteTapped()
            try require(!reopened.pendingDraftBuffers().contains(where: { $0.key == "review-note:\(original.id)" }), "saved review draft was not cleared")
        } else {
            try require(false, "review composer missing")
        }
        // The follower dashboard (note + account claim) now opens as a sheet from 账号, so check it directly.
        recoveredSplit.switchMode(.accounts)
        let follower = recoveredSplit.detailController.followers
        if let action = follower.note.action {
            try require(follower.note.stringValue == "Recovered follower note", "follower draft did not load into its composer")
            _ = NSApplication.shared.sendAction(action, to: follower, from: follower.note)
            try require(!reopened.pendingDraftBuffers().contains(where: { $0.key == "follower-note:" }), "saved follower draft was not cleared")
        } else {
            try require(false, "follower composer missing")
        }
        let events = root.appendingPathComponent("events.ndjson")
        try files.removeItem(at: events)
        try files.createDirectory(at: events, withIntermediateDirectories: false)
        recoveredSplit.switchMode(.studio, itemID: original.id)
        let recoveredStudio = recoveredSplit.detailController.studioView
        recoveredStudio.scriptTextView.string = "Saved despite log failure"
        try require(recoveredStudio.commitScriptEdits(quiet: true) && recoveredStudio.statusHintLabel.stringValue == reopened.lastPersistWarning && recoveredStudio.statusHintLabel.textColor == .systemOrange, "Studio did not show the committed-with-warning result")
        print("no-lost-work-ui: denied save, cancelled/discarded navigation, recovery and warning OK")
    }

    @MainActor
    static func checkNoLostWork(root: URL) throws {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw NSError(domain: "NoLostWork", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        }

        let files = FileManager.default
        let store = WorkspaceStore(rootOverride: root)
        store.createItem(title: "Durable fixture")
        let initialState = try Data(contentsOf: store.stateURL)
        let initialRevision = store.snapshot.revision
        var edited = store.items[0]
        edited.body = "Unsaved edit"
        do {
            try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
            try require(!store.update(item: edited) && store.errorMessage != nil, "denied edit must return false")
            try require(!store.addPackagingOption(itemID: edited.id, label: "Denied", title: "Denied", coverText: "", hookText: "", ratio: "3:4"), "denied packaging must return false")
            try require(!store.addStoryboardShot(itemID: edited.id, shotType: "Denied", visual: "Denied", voice: "", seconds: 5, assetHint: ""), "denied storyboard must return false")
            try require(!store.saveStyleCard(name: "Denied", summary: "", tone: "", opening: "", avoidCSV: ""), "denied style card must return false")
            try require(try Data(contentsOf: store.stateURL) == initialState, "denied edit changed state bytes")
        }

        let events = root.appendingPathComponent("events.ndjson")
        let savedEvents = root.appendingPathComponent("saved-events")
        let initialEvents = try Data(contentsOf: events)
        try files.moveItem(at: events, to: savedEvents)
        try files.createDirectory(at: events, withIntermediateDirectories: false)
        var reopened = store
        for offset in 1...2 {
            edited.body = "Durable edit \(offset)"
            try require(reopened.update(item: edited) && reopened.lastPersistWarning != nil, "journal failure masked a committed edit")
            let committed = try Data(contentsOf: store.stateURL)
            reopened = WorkspaceStore(rootOverride: root)
            try require(reopened.items.first?.body == edited.body && reopened.snapshot.revision == initialRevision + offset &&
                        reopened.errorMessage?.contains("操作记录无法写入") == true, "failed recovery did not load committed state")
            try require(try Data(contentsOf: store.stateURL) == committed, "failed recovery changed state bytes")
            try require(files.fileExists(atPath: store.pendingCommitURL.path), "failed recovery dropped the journal")
            try require(try !files.contentsOfDirectory(atPath: root.path).contains(where: { $0.hasPrefix("corrupt-") }), "valid state was quarantined")
        }
        try files.removeItem(at: events)
        try files.moveItem(at: savedEvents, to: events)
        reopened = WorkspaceStore(rootOverride: root)
        let recoveredEvents = try Data(contentsOf: events)
        let revisions = try recoveredEvents.dropFirst(initialEvents.count).split(separator: 0x0A).map {
            (try JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])?["revision"] as? Int
        }
        try require(reopened.errorMessage == nil && revisions == [initialRevision + 1, initialRevision + 2], "pending events not replayed once in revision order")
        _ = WorkspaceStore(rootOverride: root)
        try require(try Data(contentsOf: events) == recoveredEvents && !files.fileExists(atPath: store.pendingCommitURL.path), "reopening replayed a recovered event")

        let receipts = root.appendingPathComponent("handoff/receipts.ndjson")
        try files.createDirectory(at: receipts, withIntermediateDirectories: false)
        let receipt = ["id": "no-lost-work-receipt", "idempotencyKey": "no-lost-work"]
        try reopened.persist(reason: "receipt_probe", receipt: receipt)
        try require(reopened.lastPersistWarning != nil, "receipt failure did not set a warning")
        try files.removeItem(at: receipts)
        let eventsBeforeRetry = try Data(contentsOf: events).split(separator: 0x0A).count
        try reopened.persist(reason: "receipt_probe_retry")
        let receiptLines = try Data(contentsOf: receipts).split(separator: 0x0A).count
        let eventsAfterRetry = try Data(contentsOf: events).split(separator: 0x0A).count
        try require(reopened.lastPersistWarning == nil && receiptLines == 1 && eventsAfterRetry == eventsBeforeRetry + 1 &&
                    reopened.hasReceipt(id: receipt["id"], idempotencyKey: receipt["idempotencyKey"]), "receipt replay duplicated the event or left the warning")

        let draftKey = "item:\(edited.id):body"
        let stateBeforeDraft = try Data(contentsOf: store.stateURL)
        let hashBeforeDraft = reopened.snapshot.hash
        let eventsBeforeDraft = try Data(contentsOf: events)
        let backups = root.appendingPathComponent("backups", isDirectory: true)
        let backupNames = try Set(files.contentsOfDirectory(atPath: backups.path))
        try reopened.writeDraftBuffer(key: draftKey, text: "draft")
        try require(reopened.pendingDraftBuffers().map(\.text) == ["draft"], "draft did not round trip")
        let start = DispatchTime.now().uptimeNanoseconds
        try reopened.writeDraftBuffer(key: draftKey, text: String(repeating: "x", count: 100_000))
        let draftMS = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        let drafts = root.appendingPathComponent("drafts")
        let filename = try files.contentsOfDirectory(atPath: drafts.path).first ?? ""
        let mode = try files.attributesOfItem(atPath: drafts.appendingPathComponent(filename).path)[.posixPermissions] as? Int
        let dirMode = try files.attributesOfItem(atPath: drafts.path)[.posixPermissions] as? Int
        try require(filename.count == 69 && mode == 0o600 && dirMode == 0o700, "draft filename or permissions are incorrect")
        let brokenDraft = drafts.appendingPathComponent("broken.json")
        try Data("{invalid".utf8).write(to: brokenDraft)
        reopened = WorkspaceStore(rootOverride: root)
        let pending = reopened.pendingDraftBuffers()
        try require(pending.count == 1 && pending.first?.key == draftKey && pending.first?.text.utf8.count == 100_000, "reopen did not recover the overwritten draft")
        reopened.clearDraftBuffer(key: draftKey)
        reopened.clearDraftBuffer(key: draftKey)
        try require(reopened.pendingDraftBuffers().isEmpty && files.fileExists(atPath: brokenDraft.path), "draft clear or invalid draft retention failed")
        try require(try Data(contentsOf: store.stateURL) == stateBeforeDraft && reopened.snapshot.hash == hashBeforeDraft &&
                    Data(contentsOf: events) == eventsBeforeDraft && Set(files.contentsOfDirectory(atPath: backups.path)) == backupNames,
                    "draft changed state, events or backups")

        for (folder, corruption) in [("truncated", Data("{invalid".utf8)), ("hash-mismatch", Data(String(decoding: stateBeforeDraft, as: UTF8.self).replacingOccurrences(of: "Durable fixture", with: "Tampered fixture").utf8))] {
            let damaged = WorkspaceStore(rootOverride: root.appendingPathComponent(folder))
            try stateBeforeDraft.write(to: damaged.stateURL, options: .atomic)
            _ = try damaged.createBackup()
            try corruption.write(to: damaged.stateURL, options: .atomic)
            let restored = WorkspaceStore(rootOverride: damaged.appRoot)
            try require(restored.items.first?.title == "Durable fixture" && restored.errorMessage == nil &&
                        restored.statusMessage.contains("已从最近备份恢复"), "corrupt state was not restored: \(folder)")
            try require(try files.contentsOfDirectory(atPath: damaged.appRoot.path).filter { $0.hasPrefix("corrupt-") }.count == 1, "corrupt state was not quarantined: \(folder)")
        }
        print(String(format: "no-lost-work: PASS (100 KB draft write %.3f ms)", draftMS))
    }
}
