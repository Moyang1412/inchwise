import Darwin
import Foundation

/// The three 3.1 locations share one lstat-based compatibility rule.  This file deliberately does not resolve
/// symlinks through FileManager so an old application can keep using the compatibility link.
struct DataLocationResolution: Sendable {
    let url: URL
    let conflict: Bool
    let warning: String?
}

enum DataLocations {
    enum Kind { case main, budget, sidecar }

    static func mainRoot(support: URL) -> URL { resolve(kind: .main, support: support).url }
    static func budgetRoot(support: URL) -> URL { resolve(kind: .budget, support: support).url }
    static func sidecarRoot(support: URL) -> URL { resolve(kind: .sidecar, support: support).url }
    static func main(support: URL) -> DataLocationResolution { resolve(kind: .main, support: support) }
    static func budget(support: URL) -> DataLocationResolution { resolve(kind: .budget, support: support) }
    static func sidecar(support: URL) -> DataLocationResolution { resolve(kind: .sidecar, support: support) }

    static func resolve(kind: Kind, support: URL) -> DataLocationResolution {
        let oldName: String
        let newPath: URL
        let oldPath: URL
        switch kind {
        case .main:
            oldName = "MediaWorkbench"
            oldPath = support.appendingPathComponent(oldName, isDirectory: true)
            newPath = support.appendingPathComponent("Inchwise", isDirectory: true)
        case .budget:
            oldName = "CutLoomBudget"
            oldPath = support.appendingPathComponent(oldName, isDirectory: true)
            newPath = support.appendingPathComponent("Inchwise", isDirectory: true).appendingPathComponent("budget", isDirectory: true)
        case .sidecar:
            oldName = "CutLoomSidecar"
            oldPath = support.appendingPathComponent(oldName, isDirectory: true)
            newPath = support.appendingPathComponent("Inchwise", isDirectory: true).appendingPathComponent("sidecar", isDirectory: true)
        }
        let old = kindInfo(oldPath)
        if kind != .main {
            // Budget and profiles live inside Inchwise only while it is a real folder. If Inchwise is a link (or a
            // file), lstat of Inchwise/budget would follow it out of Application Support: keep an unmoved old folder,
            // and otherwise refuse (for the budget that stops TikHub requests) rather than count somewhere else.
            let parent = kindInfo(support.appendingPathComponent("Inchwise", isDirectory: true))
            if parent.exists && !parent.isDirectory {
                if old.isDirectory { return DataLocationResolution(url: oldPath, conflict: false, warning: nil) }
                return conflict(oldPath, newPath, "Inchwise 不是一个真正的文件夹")
            }
        }
        let new = kindInfo(newPath)
        let expectedTarget: String
        switch kind {
        case .main: expectedTarget = "Inchwise"
        case .budget: expectedTarget = "Inchwise/budget"
        case .sidecar: expectedTarget = "Inchwise/sidecar"
        }

        if old.isLink {
            if old.target == expectedTarget {
                return DataLocationResolution(url: newPath, conflict: false, warning: nil)
            }
            return DataLocationResolution(url: newPath, conflict: true, warning: conflictText(oldPath, newPath, "旧路径是指向其他位置的符号链接"))
        }
        if old.isDirectory && !new.exists {
            return DataLocationResolution(url: oldPath, conflict: false, warning: nil)
        }
        if !old.exists && new.isDirectory {
            return DataLocationResolution(url: newPath, conflict: false, warning: nil)
        }
        if !old.exists && !new.exists {
            return DataLocationResolution(url: newPath, conflict: false, warning: nil)
        }
        if old.isDirectory && new.isDirectory {
            if kind == .main {
                let oldState = oldPath.appendingPathComponent("state.json").isRegularFile
                let newState = newPath.appendingPathComponent("state.json").isRegularFile
                if oldState != newState {
                    return DataLocationResolution(url: oldState ? oldPath : newPath, conflict: true,
                                                  warning: conflictText(oldPath, newPath, "两份主数据中只有一份有 state.json"))
                }
            }
            let reason = kind == .budget ? "发现两份额度记录" : kind == .sidecar ? "发现两份 Chrome profile 数据" : "发现两份主数据"
            return DataLocationResolution(url: oldPath, conflict: true, warning: conflictText(oldPath, newPath, reason))
        }
        return conflict(oldPath, newPath, "数据路径类型冲突")
    }

    private struct Info {
        let exists: Bool
        let isDirectory: Bool
        let isLink: Bool
        let target: String?
    }

    private static func kindInfo(_ url: URL) -> Info {
        var st = stat()
        let result = url.path.withCString { lstat($0, &st) }
        guard result == 0 else { return Info(exists: false, isDirectory: false, isLink: false, target: nil) }
        let link = (st.st_mode & S_IFMT) == S_IFLNK
        var target: String?
        if link {
            var bytes = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
            let count = url.path.withCString { readlink($0, &bytes, bytes.count - 1) }
            if count >= 0 { target = String(decoding: bytes.prefix(Int(count)).map(UInt8.init), as: UTF8.self) }
        }
        return Info(exists: true, isDirectory: (st.st_mode & S_IFMT) == S_IFDIR, isLink: link, target: target)
    }

    private static func conflict(_ old: URL, _ new: URL, _ reason: String) -> DataLocationResolution {
        DataLocationResolution(url: old, conflict: true, warning: conflictText(old, new, reason))
    }

    private static func conflictText(_ old: URL, _ new: URL, _ reason: String) -> String {
        "\(reason)，没有搬动。\n旧路径：\(old.path)\n新路径：\(new.path)"
    }
}

private extension URL {
    var isRegularFile: Bool {
        var st = stat()
        guard path.withCString({ lstat($0, &st) }) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG
    }
}
