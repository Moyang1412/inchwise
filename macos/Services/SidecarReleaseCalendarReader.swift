import Foundation
import SQLite3

@MainActor
enum SidecarReleaseCalendarReader {
    private enum Source: Equatable {
        case defaultSidecar, configured(String), isolated(URL)

        @MainActor var databaseURL: URL? {
            switch self {
            case .defaultSidecar:
                return SidecarBridgeService.shared.resolveSidecarDirectory()?.appendingPathComponent("data/hub.db")
            case .configured(let path):
                guard path != ":memory:" else { return nil }
                if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
                return SidecarBridgeService.shared.resolveSidecarDirectory()?.appendingPathComponent(path)
            case .isolated(let url):
                return url
            }
        }
    }

    private struct TaskKey: Hashable {
        let itemID: String
        let platform: String
    }

    private static var cached: (source: Source, states: [TaskKey: String])?

    static func taskState(itemID: String, platform: String, environment: [String: String], isolatedRoot: URL?) -> String? {
        let source: Source
        if let isolatedRoot {
            source = .isolated(isolatedRoot.appendingPathComponent("sidecar/data/hub.db"))
        } else if let path = environment["SIDECAR_DB"], !path.isEmpty {
            source = .configured(path)
        } else {
            source = .defaultSidecar
        }
        if cached?.source != source {
            cached = (source, source.databaseURL.map(readStates) ?? [:])
            // One synchronous calendar reload can look up many entries. Read a fresh snapshot on the next reload.
            DispatchQueue.main.async { cached = nil }
        }
        return cached?.states[TaskKey(itemID: itemID, platform: platform)]
    }

    private static func readStates(from url: URL) -> [TaskKey: String] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            return [:]
        }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT episode_id, platform, state FROM tasks", -1, &statement, nil) == SQLITE_OK else {
            return [:]
        }
        var result: [TaskKey: String] = [:]
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            if let itemID = sqlite3_column_text(statement, 0), let platform = sqlite3_column_text(statement, 1),
               let state = sqlite3_column_text(statement, 2) {
                let key = TaskKey(itemID: String(cString: itemID), platform: String(cString: platform))
                result[key] = String(cString: state)
            }
            step = sqlite3_step(statement)
        }
        return step == SQLITE_DONE ? result : [:]
    }
}
