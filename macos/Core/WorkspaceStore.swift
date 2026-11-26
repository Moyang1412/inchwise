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
    let dataLocationWarning: String?
    var onChange: (() -> Void)?

    let fileManager = FileManager.default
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

    /// `readOnly` loads without writing anything (no initialize, migration, asset index or inbox scan) — for CLI
    /// commands like `account list` and `--dry-run`, which used to get a writable load from here before their own.
    init(rootOverride: URL? = nil, readOnly: Bool = false) {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        integrationCredentials = IntegrationCredentials(usesKeychain: rootOverride == nil)
        if let rootOverride {
            appRoot = rootOverride
            dataLocationWarning = nil
        } else {
            let location = DataLocations.main(support: support)
            appRoot = location.url
            dataLocationWarning = location.warning
        }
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
                        throw NSError(domain: "Inchwise", code: 1, userInfo: [NSLocalizedDescriptionKey: "状态哈希校验失败"])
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
            let indexed = false
            let seededAccounts = ensurePresetAccountsIfNeeded()
            let prunedWeChatZeros = readOnlyDryRun ? false : pruneWeChatPlaceholderZeroSnapshots()
            let knownHash = (legacyHash || migrated || reconciled || indexed || seededAccounts || prunedWeChatZeros) ? nil : snapshot.hash
            let metaUpdated = ensureCoreMeta(knownHash: knownHash)
            if !readOnlyDryRun && (migrated || reconciled || indexed || seededAccounts || prunedWeChatZeros || metaUpdated) {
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

}
