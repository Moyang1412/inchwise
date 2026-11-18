import CryptoKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class WorkspaceStore {
    var items: [ContentItem] = [] { didSet { itemsGeneration &+= 1 } }
    private(set) var itemsGeneration = 0
    var accounts: [AccountRecord] = []
    var accountSnapshots: [AccountSnapshotRecord] = []
    var snapshot = CoreSnapshot(stateID: "", revision: 0, hash: "")
    var selectedID: String?
    var selectedAccountID: String?
    var statusMessage = ""
    var errorMessage: String?
    var lastPersistWarning: String?
    var onChange: (() -> Void)?

    let fileManager = FileManager.default
    let generationProvider: TextGenerationProvider = DeterministicTemplateProvider()
    let remoteGenerationProvider: OpenAICompatibleTextProvider?
    let integrationCredentials: IntegrationCredentials
    let appRoot: URL
    let stateURL: URL
    let lockURL: URL
    let pendingEventURL: URL
    let pendingCommitURL: URL
    let legacyStateURL: URL
    var rawState: [String: Any] = [:] { didSet { canonicalPayload = nil } }
    var canonicalPayload: CanonicalJSON.StatePayload?
    var verifiedStateBytes: (data: Data, hash: String, payload: CanonicalJSON.StatePayload)?
    var pendingContentScan: ContentDirectoryScan?
    var inboxMonitorSource: DispatchSourceFileSystemObject?

    init(rootOverride: URL? = nil) {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        remoteGenerationProvider = OpenAICompatibleTextProvider()
        integrationCredentials = IntegrationCredentials(usesKeychain: rootOverride == nil)
        appRoot = rootOverride ?? support.appendingPathComponent("MediaWorkbench", isDirectory: true)
        stateURL = appRoot.appendingPathComponent("state.json")
        lockURL = appRoot.appendingPathComponent("state.lock")
        pendingEventURL = appRoot.appendingPathComponent("pending-event.json")
        pendingCommitURL = appRoot.appendingPathComponent("pending-commit.json")
        legacyStateURL = rootOverride == nil
            ? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".dsh/media-desk/state.json")
            : appRoot.appendingPathComponent("legacy/state.json")
        load()
    }

    deinit {
        inboxMonitorSource?.cancel()
    }

    func configuredRemoteGenerationProvider() throws -> OpenAICompatibleTextProvider {
        if let custom = remoteGenerationProvider { return custom }
        return OpenAICompatibleTextProvider(deepSeekKey: try integrationCredentials.credential(for: .deepSeek))
    }

    var selectedItem: ContentItem? {
        guard let selectedID else { return nil }
        return items.first(where: { $0.id == selectedID })
    }

    var inboxDirectory: URL { appRoot.appendingPathComponent("handoff/inbox", isDirectory: true) }
    var outboxDirectory: URL { appRoot.appendingPathComponent("handoff/outbox", isDirectory: true) }
    var archiveDirectory: URL { appRoot.appendingPathComponent("handoff/archive", isDirectory: true) }
    var rejectedDirectory: URL { appRoot.appendingPathComponent("handoff/rejected", isDirectory: true) }

    func startInboxWatcher() {
        guard inboxMonitorSource == nil else { return }
        try? fileManager.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
        securePermissions(inboxDirectory, directory: true)
        let fd = open(inboxDirectory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in self?.notify() }
        source.setCancelHandler { close(fd) }
        source.resume()
        inboxMonitorSource = source
    }

    // MARK: - Load & Recovery

    func load(scanAccountInbox: Bool = true, readOnlyDryRun: Bool = false) {
        var invalidState = false
        var recoveryError: String?
        do {
            if !readOnlyDryRun {
                try fileManager.createDirectory(at: appRoot, withIntermediateDirectories: true)
                securePermissions(appRoot, directory: true)
                try fileManager.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
                securePermissions(inboxDirectory, directory: true)

                if !fileManager.fileExists(atPath: stateURL.path), fileManager.fileExists(atPath: legacyStateURL.path) {
                    try importLegacyState()
                }
            }
            if fileManager.fileExists(atPath: stateURL.path) {
                invalidState = true
                let data = try Data(contentsOf: stateURL)
                rawState = try decodeStateObject(data)
                let loadedMeta = rawState["coreMeta"] as? [String: Any] ?? [:]
                let payload: CanonicalJSON.StatePayload
                let loadedHash: String
                if let verifiedStateBytes, data == verifiedStateBytes.data {
                    payload = verifiedStateBytes.payload
                    loadedHash = verifiedStateBytes.hash
                } else {
                    payload = CanonicalJSON.StatePayload(rawState)
                    loadedHash = payload.hash()
                }
                if let storedHash = loadedMeta["stateHash"], storedHash as? String != loadedHash {
                    throw NSError(domain: "MediaWorkbench", code: 1, userInfo: [NSLocalizedDescriptionKey: "状态哈希校验失败"])
                }
                invalidState = false
                verifiedStateBytes = (data, loadedHash, payload)
                snapshot = CoreSnapshot(
                    stateID: loadedMeta["stateId"] as? String ?? "",
                    revision: loadedMeta["revision"] as? Int ?? 0,
                    hash: loadedHash
                )
                if !readOnlyDryRun, fileManager.fileExists(atPath: pendingCommitURL.path) || fileManager.fileExists(atPath: pendingEventURL.path) {
                    do {
                        try acquireLock()
                        defer { releaseLock() }
                        try recoverPendingRecords(stateHash: stateHash(for: readObject(from: stateURL)))
                    } catch {
                        recoveryError = "操作记录无法写入（\(error.localizedDescription)）。内容已正常加载，修复后重启会自动补写。"
                    }
                }
            } else {
                rawState = emptyState()
                _ = migrateToEnvelope()
                _ = ensurePresetAccountsIfNeeded()
                _ = ensureCoreMeta()
                if !readOnlyDryRun {
                    try persist(reason: "initialize")
                }
            }
            let preReconcileSnapshot = snapshot
            let migrated = migrateToEnvelope()
            let reconciled = reconcileEpisodeProjection()
            let indexed = readOnlyDryRun ? false : indexNativeAssets()
            let seededAccounts = ensurePresetAccountsIfNeeded()
            let knownHash = (migrated || reconciled || indexed || seededAccounts) ? nil : snapshot.hash
            let metaUpdated = ensureCoreMeta(knownHash: knownHash)
            if !readOnlyDryRun && (migrated || reconciled || indexed || seededAccounts || metaUpdated) {
                snapshot = preReconcileSnapshot
                try persist(reason: migrated ? "migrate" : "reconcile")
            } else if knownHash != nil, !metaUpdated, let verifiedStateBytes, verifiedStateBytes.hash == snapshot.hash {
                canonicalPayload = verifiedStateBytes.payload
            }
            rebuildItems()
            selectedID = items.first?.id
            statusMessage = "已加载本地工作台 (\(items.count) 条内容)"
            if scanAccountInbox && !readOnlyDryRun {
                _ = scanAgentAccountInbox()
            }
            if !readOnlyDryRun { pruneBackups() }
            errorMessage = recoveryError
        } catch {
            if invalidState, !readOnlyDryRun, let backup = latestBackup(), let restored = try? readObject(from: backup) {
                let broken = appRoot.appendingPathComponent("corrupt-\(timestampedName())")
                do {
                    try fileManager.moveItem(at: stateURL, to: broken)
                    rawState = restored
                    _ = migrateToEnvelope()
                    _ = ensureCoreMeta()
                    do {
                        try persist(reason: "recover_backup")
                    } catch {
                        try? fileManager.moveItem(at: broken, to: stateURL)
                        throw error
                    }
                    rebuildItems()
                    selectedID = items.first?.id
                    statusMessage = "检测到状态损坏，已从最近备份恢复"
                    errorMessage = nil
                } catch {
                    errorMessage = "恢复备份失败：\(error.localizedDescription)"
                }
            } else {
                errorMessage = "读取工作台失败：\(error.localizedDescription)"
            }
        }
        notify()
    }

    // MARK: - Core Item CRUD & Timing

    func createItem(title: String = "新想法", body: String = "", kind: String = "note", audienceMyth: String = "", coreHook: String = "", sourceURL: String? = nil, platform: String? = nil, tags: [String] = [], sourceReviewItemID: String? = nil) {
        let id = "native_" + UUID().uuidString.lowercased()
        let now = ISO8601DateFormatter().string(from: Date())
        var row: [String: Any] = [
            "id": id,
            "kind": kind,
            "title": title,
            "body": body,
            "status": "idea",
            "tags": tags,
            "platform": (platform?.isEmpty == false ? platform! : NSNull()),
            "scheduledAt": NSNull(),
            "createdAt": now,
            "objectRevision": 0,
            "audienceMyth": audienceMyth,
            "coreHook": coreHook,
            "wordsPerMinute": 240,
            "packagingOptions": [[String: Any]](),
            "storyboardShots": [[String: Any]](),
            "reviewNotes": [[String: Any]](),
            "hypotheses": [[String: Any]](),
        ]
        if let sourceURL, !sourceURL.isEmpty { row["url"] = sourceURL }
        if let sourceReviewItemID { row["sourceReviewItemID"] = sourceReviewItemID }
        var rows = rawState["items"] as? [[String: Any]] ?? []
        rows.insert(row, at: 0)
        rawState["items"] = rows

        var episodes = rawState["episodes"] as? [[String: Any]] ?? []
        episodes.insert([
            "id": id, "title": title, "body": body, "kind": kind,
            "status": "idea", "tags": tags, "createdAt": now, "updatedAt": now,
            "sourceRefs": ["native:item:\(id)"] + (sourceReviewItemID.map { ["native:item:\($0)"] } ?? []),
        ], at: 0)
        rawState["episodes"] = episodes

        do {
            try persist(reason: "create_item")
            rebuildItems()
            selectedID = id
            statusMessage = "已创建新内容"
            errorMessage = nil
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "创建失败：\(error.localizedDescription)"
        }
        notify()
    }

    @discardableResult
    func update(item: ContentItem, notifyObservers: Bool = true) -> Bool {
        var rows = rawState["items"] as? [[String: Any]] ?? []
        guard let index = rows.firstIndex(where: { ($0["id"] as? String) == item.id }) else { return false }
        var payload = canonicalPayload
        let now = ISO8601DateFormatter().string(from: Date())
        let nextObjectRev = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? item.objectRevision) + 1
        rows[index]["title"] = item.title
        rows[index]["body"] = item.body
        rows[index]["status"] = item.status
        rows[index]["tags"] = item.tags
        rows[index]["platform"] = item.platform ?? NSNull()
        rows[index]["scheduledAt"] = item.scheduledAt ?? NSNull()
        rows[index]["objectRevision"] = nextObjectRev
        rows[index]["audienceMyth"] = item.audienceMyth
        rows[index]["coreHook"] = item.coreHook
        rows[index]["wordsPerMinute"] = item.wordsPerMinute
        rows[index]["packagingOptions"] = item.packagingOptions.map { $0.toDict() }
        rows[index]["storyboardShots"] = item.storyboardShots.map { $0.toDict() }
        rows[index]["reviewNotes"] = item.reviewNotes.map { $0.toDict() }
        rows[index]["hypotheses"] = item.hypotheses.map { $0.toDict() }
        if let sourceURL = item.sourceURL, !sourceURL.isEmpty { rows[index]["url"] = sourceURL }
        var drafts = rows[index]["drafts"] as? [String: Any] ?? [:]
        if var existing = drafts["script"] as? [String: Any] {
            existing["text"] = item.body
            existing["by"] = "user"
            existing["at"] = now
            drafts["script"] = existing
            rows[index]["drafts"] = drafts
        }
        rawState["items"] = rows
        payload?.replaceRows("items", with: rows, changed: IndexSet(integer: index))

        var episodes = rawState["episodes"] as? [[String: Any]] ?? []
        let existingEpisodeIndex = episodes.firstIndex(where: { ($0["id"] as? String) == item.id })
        if let epIndex = existingEpisodeIndex {
            episodes[epIndex]["title"] = item.title
            episodes[epIndex]["body"] = item.body
            episodes[epIndex]["status"] = item.status == "published" ? "ready" : item.status
            episodes[epIndex]["tags"] = item.tags
            episodes[epIndex]["updatedAt"] = now
        } else {
            episodes.append([
                "id": item.id, "title": item.title, "body": item.body, "kind": item.kind,
                "status": item.status == "published" ? "ready" : item.status, "tags": item.tags,
                "createdAt": item.createdAt ?? now, "updatedAt": now, "sourceRefs": ["native:episode:\(item.id)"],
            ])
        }
        rawState["episodes"] = episodes
        payload?.replaceRows("episodes", with: episodes, changed: existingEpisodeIndex.map { IndexSet(integer: $0) } ?? [])
        let changedReleases = syncRelease(for: item)
        payload?.replaceRows("releases", with: rawState["releases"] as? [[String: Any]] ?? [], changed: changedReleases)

        do {
            try persist(reason: "update_item", incrementalPayload: payload)
            rebuildItems()
            selectedID = item.id
            statusMessage = "已保存更改"
            errorMessage = nil
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "保存失败：\(error.localizedDescription)"
        }
        if notifyObservers || errorMessage != nil {
            notify()
        }
        return errorMessage == nil
    }

    @discardableResult
    func duplicateItem(id: String) -> String? {
        guard var copy = (rawState["items"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == id }) else {
            return nil
        }
        let newID = "native_" + UUID().uuidString.lowercased()
        let now = ISO8601DateFormatter().string(from: Date())
        let oldTitle = copy["title"] as? String ?? "内容"
        copy["id"] = newID
        copy["title"] = "\(oldTitle) (副本)"
        copy["status"] = "idea"
        copy["scheduledAt"] = NSNull()
        copy["createdAt"] = now
        copy["objectRevision"] = 0
        copy.removeValue(forKey: "coverPath")

        var rows = rawState["items"] as? [[String: Any]] ?? []
        rows.insert(copy, at: 0)
        rawState["items"] = rows

        do {
            try persist(reason: "duplicate_item")
            rebuildItems()
            selectedID = newID
            statusMessage = "已复制条目为「\(oldTitle) (副本)」"
            errorMessage = nil
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "复制失败：\(error.localizedDescription)"
            return nil
        }
        notify()
        return newID
    }

    @discardableResult
    func deleteItem(id: String) -> Bool {
        var rows = rawState["items"] as? [[String: Any]] ?? []
        guard let idx = rows.firstIndex(where: { ($0["id"] as? String) == id }) else { return false }
        let removedTitle = rows[idx]["title"] as? String ?? id
        rows.remove(at: idx)
        rawState["items"] = rows

        var episodes = rawState["episodes"] as? [[String: Any]] ?? []
        episodes.removeAll { ($0["id"] as? String) == id }
        rawState["episodes"] = episodes

        var releases = rawState["releases"] as? [[String: Any]] ?? []
        releases.removeAll { ($0["episodeId"] as? String) == id || ($0["contentId"] as? String) == id }
        rawState["releases"] = releases

        let nextSelected: String? = rows.isEmpty ? nil : (rows[min(idx, rows.count - 1)]["id"] as? String)
        do {
            try persist(reason: "delete_item")
            CoverService.shared.invalidateCache(for: id)
            rebuildItems()
            if selectedID == id {
                selectedID = nextSelected
            }
            statusMessage = "已删除「\(removedTitle)」"
            errorMessage = nil
            notify()
            return true
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "删除失败：\(error.localizedDescription)"
            notify()
            return false
        }
    }

}
