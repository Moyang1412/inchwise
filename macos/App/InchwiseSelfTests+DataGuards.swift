import AppKit
import Foundation

extension AppDelegate {
    /// The data-loss paths an outside review found: each scenario below used to overwrite, wipe or mix up records.
    @MainActor
    static func checkDataGuards() -> String? {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("data-guards-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceStore(rootOverride: root)
        guard case .success(let account) = store.createAccount(brand: "数据测试", platform: "B站", displayName: "数据测试") else {
            return "data-guards: account fixture failed"
        }

        // A followers-only capture (浏览器助手) must keep the plays and likes already recorded that day; the manual
        // form, which edits the whole snapshot, may still clear them.
        _ = store.recordAccountSnapshot(accountId: account.id, date: "2026-11-20", followers: 100, views: 5_000, likes: 300, source: "manual")
        _ = store.recordAccountSnapshot(accountId: account.id, date: "2026-11-20", followers: 120, source: "agent:maitian-chrome", statusOverride: "active")
        let kept = store.accountSnapshots.first { $0.accountId == account.id && $0.date == "2026-11-20" }
        guard kept?.followers == 120, kept?.views == 5_000, kept?.likes == 300 else {
            return "data-guards: a followers-only capture wiped the day's plays/likes (\(String(describing: kept)))"
        }
        _ = store.recordAccountSnapshot(accountId: account.id, date: "2026-11-20", followers: 121, source: "manual")
        guard store.accountSnapshots.first(where: { $0.accountId == account.id && $0.date == "2026-11-20" })?.views == nil else {
            return "data-guards: the manual form could not clear a field"
        }

        if let failure = checkPartialEnvelope(store) { return failure }
        if let failure = checkStoreRaces() { return failure }
        print("data-guards: PASS (snapshot merge, partial envelope kept, load races)")
        return nil
    }

    /// A v2 state short of one envelope array: the migration fills that array and keeps the legacy releases,
    /// metric snapshots and accounts as they are (3.0 can't rebuild them).
    @MainActor
    private static func checkPartialEnvelope(_ store: WorkspaceStore) -> String? {
        let release: [String: Any] = ["id": "legacy-release", "episodeId": "legacy", "platform": "B站", "status": "published",
                                      "publishedAt": "2026-10-01", "accountId": "acct-legacy"]
        let metric: [String: Any] = ["id": "legacy-metric", "episodeId": "legacy", "platform": "B站", "values": ["views": 9]]
        let accounts = store.rawState["accounts"] as? [[String: Any]] ?? []
        store.rawState["schemaVersion"] = 2
        store.rawState["items"] = [["id": "legacy", "title": "旧作品", "platform": "抖音", "publishedAt": "2026-09-01"]]
        store.rawState["releases"] = [release]
        store.rawState["metricSnapshots"] = [metric]
        store.rawState.removeValue(forKey: "episodes")
        guard store.migrateToEnvelope(), (store.rawState["episodes"] as? [[String: Any]])?.count == 1,
              (store.rawState["releases"] as? [[String: Any]])?.map({ $0["id"] as? String }) == ["legacy-release"],
              (store.rawState["metricSnapshots"] as? [[String: Any]])?.map({ $0["id"] as? String }) == ["legacy-metric"],
              (store.rawState["accounts"] as? [[String: Any]])?.count == accounts.count,
              (store.rawState["accounts"] as? [[String: Any]])?.first?["brand"] as? String == accounts.first?["brand"] as? String else {
            return "data-guards: a v2 state missing episodes lost its releases, metric snapshots or accounts"
        }
        return nil
    }

    /// Two processes on one workspace: initializing must not replace what the other saved first, and a read-only
    /// load (CLI `account list`, `--dry-run`) writes nothing at all.
    @MainActor
    private static func checkStoreRaces() -> String? {
        let fm = FileManager.default
        let empty = fm.temporaryDirectory.appendingPathComponent("readonly-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: empty) }
        _ = WorkspaceStore(rootOverride: empty, readOnly: true)
        guard !fm.fileExists(atPath: empty.path) else { return "data-guards: a read-only load created the workspace" }

        let root = fm.temporaryDirectory.appendingPathComponent("race-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let first = WorkspaceStore(rootOverride: root)
        guard case .success = first.createAccount(brand: "先存", platform: "B站", displayName: "先存的账号") else {
            return "data-guards: race fixture failed"
        }
        // A second process that read "no file yet" and only now initializes: it must take the file the first saved.
        let late = WorkspaceStore(rootOverride: root, readOnly: true)
        late.loadedDiskBytes = nil
        late.rawState = late.emptyState()
        do {
            try late.persist(reason: "initialize")
            return "data-guards: initializing over another process's save was allowed"
        } catch {
            guard (error as NSError).userInfo["staleState"] as? Bool == true else { return "data-guards: race error \(error)" }
        }
        late.load()
        guard late.accounts.contains(where: { $0.displayName == "先存的账号" }),
              WorkspaceStore(rootOverride: root).accounts.contains(where: { $0.displayName == "先存的账号" }) else {
            return "data-guards: the first process's save was lost"
        }
        return nil
    }
}
