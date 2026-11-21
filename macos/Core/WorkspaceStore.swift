import CryptoKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class WorkspaceStore {
    var items: [ContentItem] = [] {
        didSet {
            itemsGeneration &+= 1
            publishCalendarCache = nil
        }
    }
    private(set) var itemsGeneration = 0
    var pipelineCache: (revision: Int, hash: String, itemsGeneration: Int, value: ContentPipeline)?
    var accounts: [AccountRecord] = [] {
        didSet {
            publishedWorksCache = nil
            publishCalendarCache = nil
        }
    }
    var accountSnapshots: [AccountSnapshotRecord] = [] { didSet { accountSnapshotIndexCache = nil } }
    var accountSnapshotIndexCache: AccountSnapshotIndex?
    var snapshot = CoreSnapshot(stateID: "", revision: 0, hash: "")
    var systemHealthTikHubCache: (revision: Int, source: IntegrationCredentials.Source)?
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
    let remoteImages: RemoteImageCache
    let stateURL: URL
    let lockURL: URL
    let pendingEventURL: URL
    let pendingCommitURL: URL
    let legacyStateURL: URL
    var rawState: [String: Any] = [:] {
        didSet {
            canonicalPayload = nil
            releaseMetricRowsCache = nil
            publishedWorksCache = nil
            publishCalendarCache = nil
        }
    }
    var publishedWorksCache: PublishedWorksIndex?
    var publishCalendarCache: PublishCalendarIndex?
    var refreshingWorkAccounts = Set<String>()
    /// notifyAccountImagesChanged's throttle: a notice was just sent, and another photo landed since.
    var imageNoticeHold: DispatchSourceTimer?
    var imageNoticeQueued = false
    var notifyCount = 0
    var inboxProposalReading: InboxProposalReading?
    /// What rebuildAccountsAndSnapshots last decoded, and from which rows.
    var built: (accounts: (rows: NSArray, records: [AccountRecord])?, snapshots: (rows: NSArray, records: [AccountSnapshotRecord])?) = (nil, nil)
    var releaseMetricRowsCache: (revision: Int, byItem: [String: [[String: Any]]])?
    var canonicalPayload: CanonicalJSON.StatePayload?
    var verifiedStateBytes: (data: Data, hash: String, payload: CanonicalJSON.StatePayload)?
    /// The state file as load() read it (nil: there was none). Initializing or migrating writes without the usual
    /// hash check, so it checks this instead: if another process (the CLI, a second window) saved in between, the
    /// write would have replaced that save with this process's stale copy.
    var loadedDiskBytes: Data?
    private var reloadingAfterRace = false
    var pendingContentScan: ContentDirectoryScan?
    var inboxMonitorSource: DispatchSourceFileSystemObject?
    var remoteGenerationTasks: [String: Task<Void, Never>] = [:]

    /// `readOnly` loads without writing anything (no initialize, migration, asset index or inbox scan) — for CLI
    /// commands like `account list` and `--dry-run`, which used to get a writable load from here before their own.
    init(rootOverride: URL? = nil, readOnly: Bool = false) {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        remoteGenerationProvider = OpenAICompatibleTextProvider()
        integrationCredentials = IntegrationCredentials(usesKeychain: rootOverride == nil)
        appRoot = rootOverride ?? support.appendingPathComponent("MediaWorkbench", isDirectory: true)
        remoteImages = RemoteImageCache(root: appRoot)
        stateURL = appRoot.appendingPathComponent("state.json")
        lockURL = appRoot.appendingPathComponent("state.lock")
        pendingEventURL = appRoot.appendingPathComponent("pending-event.json")
        pendingCommitURL = appRoot.appendingPathComponent("pending-commit.json")
        legacyStateURL = rootOverride == nil
            ? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".dsh/media-desk/state.json")
            : appRoot.appendingPathComponent("legacy/state.json")
        if readOnly { load(scanAccountInbox: false, readOnlyDryRun: true) } else { load() }
    }

    deinit {
        inboxMonitorSource?.cancel()
        for task in remoteGenerationTasks.values { task.cancel() }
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
        var legacyHash = false
        var recoveryError: String?
        do {
            if !readOnlyDryRun {
                try fileManager.createDirectory(at: appRoot, withIntermediateDirectories: true)
                securePermissions(appRoot, directory: true)
                try cleanStaleLock()
                try fileManager.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
                securePermissions(inboxDirectory, directory: true)

                if !fileManager.fileExists(atPath: stateURL.path), fileManager.fileExists(atPath: legacyStateURL.path) {
                    try importLegacyState()
                }
            }
            if fileManager.fileExists(atPath: stateURL.path) {
                invalidState = true
                let data = try Data(contentsOf: stateURL)
                loadedDiskBytes = data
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
                    legacyHash = storedHash as? String == CanonicalJSON.stateHash(for: rawState, legacy: true)
                    guard legacyHash else {
                        throw NSError(domain: "MediaWorkbench", code: 1, userInfo: [NSLocalizedDescriptionKey: "状态哈希校验失败"])
                    }
                }
                invalidState = false
                verifiedStateBytes = legacyHash ? nil : (data, loadedHash, payload)
                snapshot = CoreSnapshot(
                    stateID: loadedMeta["stateId"] as? String ?? "",
                    revision: loadedMeta["revision"] as? Int ?? 0,
                    hash: legacyHash ? (loadedMeta["stateHash"] as? String ?? loadedHash) : loadedHash
                )
                if !readOnlyDryRun, fileManager.fileExists(atPath: pendingCommitURL.path) || fileManager.fileExists(atPath: pendingEventURL.path) {
                    do {
                        try acquireLock()
                        defer { releaseLock() }
                        let current = try readObject(from: stateURL)
                        if let currentHash = validatedStoredHash(current) { try recoverPendingRecords(stateHash: currentHash) }
                    } catch {
                        recoveryError = "操作记录无法写入（\(error.localizedDescription)）。内容已正常加载，修复后重启会自动补写。"
                    }
                }
            } else {
                loadedDiskBytes = nil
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
            let knownHash = (legacyHash || migrated || reconciled || indexed || seededAccounts) ? nil : snapshot.hash
            let metaUpdated = ensureCoreMeta(knownHash: knownHash)
            if !readOnlyDryRun && (migrated || reconciled || indexed || seededAccounts || metaUpdated) {
                snapshot = preReconcileSnapshot
                try persist(reason: migrated ? "migrate" : (legacyHash ? "canonical_hash_migration" : "reconcile"))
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
            // Another process saved while this one was initializing or migrating: read what it saved, once.
            if (error as NSError).userInfo["staleState"] as? Bool == true, !reloadingAfterRace {
                reloadingAfterRace = true
                defer { reloadingAfterRace = false }
                load(scanAccountInbox: scanAccountInbox, readOnlyDryRun: readOnlyDryRun)
                return
            }
            if invalidState, !readOnlyDryRun {
                do {
                    let recoveryMessage = try recoverCorruptState()
                    rebuildItems()
                    selectedID = items.first?.id
                    statusMessage = recoveryMessage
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
        updateItem(item, notifyObservers: notifyObservers, retryOnConflict: true)
    }

    private static func editableFields(_ item: ContentItem) -> [String: Any] {
        ["title": item.title, "body": item.body, "status": item.status, "tags": item.tags,
         "platform": item.platform ?? NSNull(), "scheduledAt": item.scheduledAt ?? NSNull(),
         "audienceMyth": item.audienceMyth, "coreHook": item.coreHook, "wordsPerMinute": item.wordsPerMinute,
         "packagingOptions": item.packagingOptions.map { $0.toDict() }, "storyboardShots": item.storyboardShots.map { $0.toDict() },
         "reviewNotes": item.reviewNotes.map { $0.toDict() }, "hypotheses": item.hypotheses.map { $0.toDict() },
         "url": item.sourceURL ?? ""]
    }

    private func updateItem(_ item: ContentItem, notifyObservers: Bool, retryOnConflict: Bool) -> Bool {
        var rows = rawState["items"] as? [[String: Any]] ?? []
        guard let index = rows.firstIndex(where: { ($0["id"] as? String) == item.id }) else { return false }
        let baseRow = rows[index]
        let desiredFields = Self.editableFields(item)
        var payload = canonicalPayload
        let now = ISO8601DateFormatter().string(from: Date())
        let nextObjectRev = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? item.objectRevision) + 1
        for (key, value) in desiredFields where key != "url" || (value as? String) != "" { rows[index][key] = value }
        rows[index]["objectRevision"] = nextObjectRev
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
            let baseID = snapshot.stateID
            let reloaded = reloadFromDiskAfterFailure()
            errorMessage = "保存失败：\(error.localizedDescription)"
            let failure = error as NSError
            if failure.domain == "MediaWorkbench", failure.userInfo["staleState"] as? Bool == true {
                let baseFields = Self.editableFields(ContentItem(raw: baseRow))
                func equal(_ left: Any?, _ right: Any?) -> Bool {
                    CanonicalJSON.encode(left ?? NSNull()) == CanonicalJSON.encode(right ?? NSNull())
                }
                let edits = desiredFields.filter { key, value in
                    (key != "url" || (value as? String) != "") && !equal(value, baseFields[key])
                }
                if reloaded, retryOnConflict, baseID == snapshot.stateID,
                   let freshRow = (rawState["items"] as? [[String: Any]])?.first(where: { $0["id"] as? String == item.id }) {
                    let freshFields = Self.editableFields(ContentItem(raw: freshRow))
                    if edits.allSatisfy({ equal(baseFields[$0.key], freshFields[$0.key]) || equal($0.value, freshFields[$0.key]) }) {
                        let merged = ContentItem(raw: freshRow.merging(edits) { _, new in new })
                        if edits.allSatisfy({ equal($0.value, freshFields[$0.key]) }) {
                            errorMessage = nil
                            if notifyObservers { notify() }
                            return true
                        }
                        return updateItem(merged, notifyObservers: notifyObservers, retryOnConflict: false)
                    }
                }
                if !edits.isEmpty {
                    do {
                        try saveConflictingEdit(itemID: item.id, fields: edits)
                        errorMessage = "保存失败：\(error.localizedDescription)。\(reloaded ? "另一个窗口改了同一条内容，你的修改已留作草稿" : "无法校验磁盘上的最新状态，你的修改已留作草稿")"
                    } catch {
                        errorMessage = "保存失败：状态已被另一个进程更新，且草稿未能写入（\(error.localizedDescription)）"
                    }
                }
            }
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

/// The handoff inbox as last read (WorkspaceStore+Handoff), and what it was read against.
struct InboxProposalReading {
    struct Key: Equatable { let files: [String]; let contents: [Data?]; let revision: Int; let hash: String; let items: Int }
    let key: Key
    let proposals: [PendingInboxProposal]
}
