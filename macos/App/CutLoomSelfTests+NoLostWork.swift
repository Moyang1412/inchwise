import AppKit
import Foundation

extension AppDelegate {
    /// An account's follower note left unsaved comes back after a relaunch: the banner counts it (and nothing left over
    /// from the old item pages), 恢复 puts it back in its composer, and saving it clears the draft.
    @MainActor
    static func checkNoLostWorkUI(root: URL) throws {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw NSError(domain: "NoLostWorkUI", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        }
        let store = WorkspaceStore(rootOverride: root)
        try store.writeDraftBuffer(key: "item:deleted:body", text: "Orphan")
        try store.writeDraftBuffer(key: "review-note:old", text: "Old review")
        try store.writeDraftBuffer(key: "follower-note:", text: "Recovered follower note")
        let reopened = WorkspaceStore(rootOverride: root)
        let recoveredSplit = MainSplitViewController(store: reopened, persistLayout: false)
        _ = recoveredSplit.view
        try require(recoveredSplit.draftBannerText == "发现 1 处上次没保存的文字", "draft banner counted an old item draft (\(recoveredSplit.draftBannerText ?? "none"))")
        recoveredSplit.restoreStartupDrafts()
        try require(recoveredSplit.draftBannerText == nil, "recovery did not hide the banner")
        recoveredSplit.switchMode(.accounts)
        let follower = recoveredSplit.detailController.followers
        guard let action = follower.note.action else { return try require(false, "follower composer missing") }
        try require(follower.note.stringValue == "Recovered follower note", "follower draft did not load into its composer")
        _ = NSApplication.shared.sendAction(action, to: follower, from: follower.note)
        try require(!reopened.pendingDraftBuffers().contains(where: { $0.key == "follower-note:" }), "saved follower draft was not cleared")
        print("no-lost-work-ui: follower note recovery OK")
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
