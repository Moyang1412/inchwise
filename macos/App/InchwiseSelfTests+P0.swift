import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    /// A lock left by a process that died is taken over at once, not after the 15 s wait.
    static func verifyP0_8(store: WorkspaceStore, tmp: URL) -> String? {
        // 1. Dead-PID lock reclaim must succeed immediately without 15s wait
        let lockPath = store.appRoot.appendingPathComponent("state.lock").path
        try? "pid=999999\n".write(toFile: lockPath, atomically: true, encoding: .utf8)
        let lockStart = Date()
        do {
            try store.acquireLock()
            store.releaseLock()
        } catch {
            return "P0-8 acquireLock failed to reclaim dead PID lock: \(error.localizedDescription)"
        }
        let lockElapsed = Date().timeIntervalSince(lockStart)
        guard lockElapsed < 0.5 else {
            return "P0-8 acquireLock took too long on dead PID lock: \(lockElapsed)s"
        }

        return nil
    }
}
