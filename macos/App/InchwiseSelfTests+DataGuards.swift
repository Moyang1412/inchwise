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
        if let failure = checkIsolatedWorkspaceRoots() { return failure }
        print("data-guards: PASS (snapshot merge, partial envelope kept, load races, isolated CLI roots)")
        return nil
    }

    @MainActor
    private static func checkIsolatedWorkspaceRoots() -> String? {
        let fm = FileManager.default
        let fixture = fm.temporaryDirectory.appendingPathComponent("isolated-root-guards-\(UUID().uuidString)", isDirectory: true)
        let support = fixture.appendingPathComponent("Library/Application Support", isDirectory: true)
        let home = fixture.appendingPathComponent("home", isDirectory: true)
        let inchwise = support.appendingPathComponent("Inchwise", isDirectory: true)
        let oldMain = support.appendingPathComponent(DataLocations.legacyMainDirectoryName, isDirectory: true)
        let legacy = home.appendingPathComponent(".dsh/media-desk", isDirectory: true)
        defer { try? fm.removeItem(at: fixture) }
        do {
            try fm.createDirectory(at: inchwise, withIntermediateDirectories: true)
            try fm.createDirectory(at: oldMain, withIntermediateDirectories: true)
            try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        } catch {
            return "data-guards: isolated-root fixture failed \(error)"
        }

        func rejected(_ root: URL, _ label: String) -> String? {
            if case .success = validateIsolatedWorkspaceRoot(root, supportDirectory: support, homeDirectory: home) {
                return "data-guards: \(label) was accepted"
            }
            return nil
        }
        if case .success = validateIsolatedWorkspaceRoot(nil, supportDirectory: support, homeDirectory: home) {
            return "data-guards: nil root was accepted"
        }
        if let failure = rejected(inchwise, "support/Inchwise") { return failure }
        if let failure = rejected(oldMain, "legacy main directory") { return failure }
        if let failure = rejected(inchwise.appendingPathComponent("subdir"), "protected child") { return failure }
        if let failure = rejected(support, "support ancestor") { return failure }
        if let failure = rejected(home, "home ancestor") { return failure }
        if let failure = rejected(URL(fileURLWithPath: "/", isDirectory: true), "filesystem ancestor") { return failure }
        if let failure = rejected(legacy, "legacy media-desk") { return failure }
        if let failure = rejected(support.appendingPathComponent("inchwise"), "lowercase Inchwise alias") { return failure }
        if let failure = rejected(support.appendingPathComponent("INCHWISE/subdir"), "uppercase Inchwise child alias") { return failure }

        let alias = fixture.appendingPathComponent("inchwise-alias", isDirectory: true)
        do {
            try fm.createSymbolicLink(at: alias, withDestinationURL: inchwise)
        } catch {
            return "data-guards: symlink fixture failed \(error)"
        }
        if let failure = rejected(alias, "protected symlink") { return failure }
        if let failure = rejected(alias.appendingPathComponent("future"), "protected symlink child") { return failure }

        let relativeAlias = fixture.appendingPathComponent("relative-protected-alias", isDirectory: true)
        let dangling = fixture.appendingPathComponent("dangling-alias", isDirectory: true)
        do {
            try fm.createSymbolicLink(atPath: relativeAlias.path,
                                     withDestinationPath: "Library/Application Support/Inchwise")
            try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: "missing-target")
        } catch {
            return "data-guards: relative or dangling symlink fixture failed \(error)"
        }
        if let failure = rejected(relativeAlias, "relative protected symlink") { return failure }
        if let failure = rejected(dangling, "dangling symlink") { return failure }

        let loopA = fixture.appendingPathComponent("loopA", isDirectory: true)
        let loopB = fixture.appendingPathComponent("loopB", isDirectory: true)
        do {
            try fm.createSymbolicLink(atPath: loopA.path, withDestinationPath: "loopB")
            try fm.createSymbolicLink(atPath: loopB.path, withDestinationPath: "loopA")
        } catch {
            return "data-guards: symlink loop fixture failed \(error)"
        }
        if let failure = rejected(loopA, "symlink loop") { return failure }

        let chainTarget = fixture.appendingPathComponent("chain-target", isDirectory: true)
        do {
            try fm.createDirectory(at: chainTarget, withIntermediateDirectories: true)
            for index in 0..<33 {
                let link = fixture.appendingPathComponent("chain-\(index)", isDirectory: true)
                let target = index + 1 < 33 ? "chain-\(index + 1)" : "chain-target"
                try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target)
            }
        } catch {
            return "data-guards: long symlink chain fixture failed \(error)"
        }
        // chain-1 has exactly 32 hops to chain-target (accepted); chain-0 has 33 hops (rejected).
        if case .failure(let error) = validateIsolatedWorkspaceRoot(fixture.appendingPathComponent("chain-1"),
                                                                     supportDirectory: support,
                                                                     homeDirectory: home) {
            return "data-guards: exact 32-hop isolated symlink chain rejected \(error)"
        }
        if let failure = rejected(fixture.appendingPathComponent("chain-0"), "symlink chain over 32 hops") { return failure }

        let chineseProtectedTarget = fixture.appendingPathComponent("中文受保护目标", isDirectory: true)
        let chineseProtectedAlias = fixture.appendingPathComponent("中文受保护别名", isDirectory: true)
        let chineseIsolated = fixture.appendingPathComponent("隔离中文目录", isDirectory: true)
        let chineseIsolatedAlias = fixture.appendingPathComponent("中文隔离链接", isDirectory: true)
        do {
            try fm.createSymbolicLink(atPath: chineseProtectedTarget.path,
                                     withDestinationPath: "Library/Application Support/Inchwise")
            try fm.createSymbolicLink(atPath: chineseProtectedAlias.path, withDestinationPath: "中文受保护目标")
            try fm.createDirectory(at: chineseIsolated, withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: chineseIsolatedAlias.path, withDestinationPath: "隔离中文目录")
        } catch {
            return "data-guards: non-ASCII symlink fixture failed \(error)"
        }
        if let failure = rejected(chineseProtectedAlias, "non-ASCII protected symlink") { return failure }
        if case .failure(let error) = validateIsolatedWorkspaceRoot(chineseIsolatedAlias,
                                                                     supportDirectory: support,
                                                                     homeDirectory: home) {
            return "data-guards: non-ASCII isolated symlink rejected \(error)"
        }

        let isolated = fixture.appendingPathComponent("independent-workspace", isDirectory: true)
        if case .failure(let error) = validateIsolatedWorkspaceRoot(isolated, supportDirectory: support, homeDirectory: home) {
            return "data-guards: independent temporary root rejected \(error)"
        }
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
