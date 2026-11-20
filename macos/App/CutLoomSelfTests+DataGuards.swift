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

        // Links: different YouTube videos are different; tracking noise and http/www don't count; path case does.
        let normalize = store.normalizeURLForMatch
        guard normalize("https://www.youtube.com/watch?v=A1&si=x") != normalize("https://youtube.com/watch?v=B2"),
              normalize("https://youtu.be/A1") == normalize("http://m.youtube.com/watch?v=A1&feature=share"),
              normalize("https://www.bilibili.com/video/BV1aB/?spm_id_from=333") == normalize("bilibili.com/video/BV1aB"),
              normalize("https://www.bilibili.com/video/BV1aB") != normalize("https://www.bilibili.com/video/bv1ab"),
              normalize("https://www.bilibili.com/video/BV1aB?p=2") != normalize("https://www.bilibili.com/video/BV1aB?p=3") else {
            return "data-guards: link matching treats different videos as one (or one as different)"
        }

        // The same work posted by two accounts on one platform keeps two release records.
        let episode = "ep-data-guards"
        let now = ISO8601DateFormatter().string(from: Date())
        store.rawState["releases"] = [["id": "release:\(episode):B站", "episodeId": episode, "platform": "B站", "status": "planned"]]
        _ = store.upsertReleaseBinding(episodeID: episode, binding: IngestReleaseBinding(platform: "B站", platformPostId: "BV1one",
            url: "https://www.bilibili.com/video/BV1one", publishedAt: nil, accountId: "acct-a"), now: now)
        _ = store.upsertReleaseBinding(episodeID: episode, binding: IngestReleaseBinding(platform: "B站", platformPostId: "BV1two",
            url: "https://www.bilibili.com/video/BV1two", publishedAt: nil, accountId: "acct-b"), now: now)
        _ = store.upsertReleaseBinding(episodeID: episode, binding: IngestReleaseBinding(platform: "B站", platformPostId: "BV1one",
            url: nil, publishedAt: "2026-11-20T10:00:00Z", accountId: "acct-a"), now: now)
        let releases = store.releaseRows(episodeID: episode)
        let byPost = Dictionary(releases.compactMap { row in (row["platformPostId"] as? String).map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
        guard releases.count == 2, byPost["BV1one"]?["accountId"] as? String == "acct-a",
              byPost["BV1two"]?["accountId"] as? String == "acct-b",
              byPost["BV1one"]?["publishedAt"] as? String == "2026-11-20T10:00:00Z" else {
            return "data-guards: a second account's post overwrote the first one's release (\(releases))"
        }

        // A proposal whose base predates a revision no Agent made (a hand edit) conflicts, even when an Agent
        // mutation on other fields happened in between.
        store.rawState["agentMutations"] = [["objectId": "obj", "afterObjectRevision": 4, "touchedFields": ["packagingOptions"]]]
        guard !store.hasFieldConflict(objectID: "obj", sinceObjectRevision: 3, currentObjectRevision: 4, touchedFields: ["body"]),
              store.hasFieldConflict(objectID: "obj", sinceObjectRevision: 3, currentObjectRevision: 5, touchedFields: ["body"]),
              store.hasFieldConflict(objectID: "obj", sinceObjectRevision: 3, currentObjectRevision: 4, touchedFields: ["packagingOptions"]) else {
            return "data-guards: a stale proposal can pass over a hand edit"
        }

        // Undoing a 排期 proposal takes back the release it added, keeping a release edited by hand since.
        let before: [[String: Any]] = [["id": "r1", "episodeId": episode, "scheduledAt": "a"]]
        let after: [[String: Any]] = before + [["id": "r2", "episodeId": episode, "scheduledAt": "b"]]
        let current: [[String: Any]] = [["id": "r1", "episodeId": episode, "scheduledAt": "hand"], ["id": "r2", "episodeId": episode, "scheduledAt": "b"]]
        let merged = ThreeWayMerge.revert(before: before, after: after, current: current) as? [[String: Any]]
        guard merged?.count == 1, merged?.first?["id"] as? String == "r1", merged?.first?["scheduledAt"] as? String == "hand" else {
            return "data-guards: release undo did not three-way merge (\(String(describing: merged)))"
        }
        // …but a release the proposal added and the user has since re-dated stays, with the new date.
        let edited: [[String: Any]] = [before[0], ["id": "r2", "episodeId": episode, "scheduledAt": "moved"]]
        let kept2 = ThreeWayMerge.revert(before: before, after: after, current: edited) as? [[String: Any]]
        guard kept2?.count == 2, kept2?.last?["scheduledAt"] as? String == "moved" else {
            return "data-guards: undo deleted a release edited by hand since (\(String(describing: kept2)))"
        }

        if let failure = checkStoreRaces() { return failure }
        print("data-guards: PASS (snapshot merge, link identity, per-account releases, stale proposals, release undo, load races)")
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
