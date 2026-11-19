import Foundation

extension AppDelegate {
    @MainActor
    static func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return condition()
    }

    @MainActor
    static func checkCanonicalHashMigration(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        var legacyState = store.rawState
        legacyState["canonicalFloatFixture"] = [0.1, 1e-7]
        var meta = legacyState["coreMeta"] as? [String: Any] ?? [:]
        let oldHash = CanonicalJSON.stateHash(for: legacyState, legacy: true)
        guard oldHash != CanonicalJSON.stateHash(for: legacyState) else { throw CocoaError(.coderInvalidValue) }
        meta["stateHash"] = oldHash
        legacyState["coreMeta"] = meta
        try JSONSerialization.data(withJSONObject: legacyState).write(to: store.stateURL, options: .atomic)
        let reopened = WorkspaceStore(rootOverride: root)
        let disk = try reopened.readObject(from: reopened.stateURL)
        guard reopened.errorMessage == nil, reopened.snapshot.revision == store.snapshot.revision + 1,
              let values = disk["canonicalFloatFixture"] as? [Double], values == [0.1, 1e-7],
              reopened.snapshot.hash == CanonicalJSON.stateHash(for: disk), reopened.snapshot.hash != oldHash else {
            throw CocoaError(.fileReadCorruptFile)
        }
        print("canonical-hash-migration: PASS")
    }

    @MainActor
    static func checkLockOwnerIdentity(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let pid = ProcessInfo.processInfo.processIdentifier
        try Data("pid=\(pid)\nstart=0:0\n".utf8).write(to: store.lockURL, options: .atomic)
        _ = WorkspaceStore(rootOverride: root)
        guard !FileManager.default.fileExists(atPath: store.lockURL.path) else { throw CocoaError(.fileWriteFileExists) }
        try Data("pid=\(pid)\n".utf8).write(to: store.lockURL, options: .atomic)
        _ = WorkspaceStore(rootOverride: root)
        guard FileManager.default.fileExists(atPath: store.lockURL.path) else { throw CocoaError(.fileNoSuchFile) }
        print("lock-pid-start-reuse: PASS")
    }
}
