import Darwin
import Foundation

struct IsolatedWorkspaceRootError: Error, Equatable, CustomStringConvertible {
    let message: String

    var description: String { message }
}

/// Checks a CLI workspace before any WorkspaceStore can create or migrate files.
/// Both the candidate and protected paths are resolved through the nearest existing ancestor so a symlink cannot
/// hide a real data directory behind a not-yet-created leaf.
func validateIsolatedWorkspaceRoot(_ rootOverride: URL?, supportDirectory: URL? = nil,
                                   homeDirectory: URL? = nil) -> Result<URL, IsolatedWorkspaceRootError> {
    guard let rootOverride else {
        return .failure(IsolatedWorkspaceRootError(
            message: "必须传 --root <临时隔离目录>，截图和 UI 校验禁止触碰真实用户数据目录"
        ))
    }

    let fileManager = FileManager.default
    var supportDirs: [URL]
    var homeDirs: [URL]
    if let supportDirectory {
        supportDirs = [supportDirectory]
    } else {
        supportDirs = [fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!]
        if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
            supportDirs.append(URL(fileURLWithPath: envHome, isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true))
        }
    }
    if let homeDirectory {
        homeDirs = [homeDirectory]
    } else {
        homeDirs = [URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)]
        if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
            homeDirs.append(URL(fileURLWithPath: envHome, isDirectory: true))
        }
    }
    var protected: [URL] = []
    for support in supportDirs {
        protected.append(support.appendingPathComponent("Inchwise", isDirectory: true))
        protected.append(support.appendingPathComponent(DataLocations.legacyMainDirectoryName, isDirectory: true))
        protected.append(DataLocations.mainRoot(support: support))
    }
    for home in homeDirs {
        protected.append(home.appendingPathComponent(".dsh/media-desk", isDirectory: true))
    }
    let candidatePaths: Set<String>
    switch resolvedWorkspacePaths(rootOverride) {
    case .success(let paths):
        candidatePaths = paths
    case .failure(let error):
        return .failure(error)
    }

    for protectedURL in protected {
        let protectedPaths: Set<String>
        switch resolvedWorkspacePaths(protectedURL) {
        case .success(let paths):
            protectedPaths = paths
        case .failure(let error):
            return .failure(error)
        }
        if candidatePaths.contains(where: { candidate in
            protectedPaths.contains { protectedPath in
                pathsOverlap(candidate, protectedPath) || identityPathsOverlap(candidate, protectedPath)
            }
        }) {
            return .failure(IsolatedWorkspaceRootError(
                message: "--root \(rootOverride.path) 与受保护的真实数据目录重叠，已拒绝以免污染用户数据"
            ))
        }
    }
    return .success(rootOverride.standardizedFileURL)
}

private func resolvedWorkspacePaths(_ url: URL) -> Result<Set<String>, IsolatedWorkspaceRootError> {
    let standardized = normalizeTemporaryPath(url.standardizedFileURL.path)
    switch resolveSymlinks(standardized) {
    case .success(let resolved):
        return .success([standardized, resolved])
    case .failure(let error):
        return .failure(error)
    }
}

private func normalizeTemporaryPath(_ path: String) -> String {
    if path == "/var" || path.hasPrefix("/var/") { return "/private" + path }
    if path == "/tmp" || path.hasPrefix("/tmp/") { return "/private" + path }
    return path
}

private func resolveSymlinks(_ path: String) -> Result<String, IsolatedWorkspaceRootError> {
    var current = normalizeTemporaryPath(URL(fileURLWithPath: path).standardizedFileURL.path)
    var visited = Set<String>()
    let maxHops = 32
    for hop in 0...maxHops {
        let components = current.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var prefix = "/"
        var replaced = false
        for index in components.indices {
            let component = components[index]
            let probe = prefix == "/" ? "/\(component)" : "\(prefix)/\(component)"
            var info = stat()
            guard probe.withCString({ lstat($0, &info) == 0 }) else {
                prefix = probe
                continue
            }
            guard (info.st_mode & S_IFMT) == S_IFLNK else {
                prefix = probe
                continue
            }
            if hop == maxHops {
                return .failure(IsolatedWorkspaceRootError(message: "符号链接层数超过 \(maxHops) 层：\(path)"))
            }
            guard visited.insert(probe).inserted else {
                return .failure(IsolatedWorkspaceRootError(message: "无法安全解析符号链接环：\(path)"))
            }
            var bytes = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
            let count = probe.withCString { readlink($0, &bytes, bytes.count - 1) }
            guard count >= 0, count < bytes.count - 1 else {
                return .failure(IsolatedWorkspaceRootError(message: "无法安全读取符号链接目标：\(path)"))
            }
            let target = String(decoding: bytes.prefix(Int(count)).map(UInt8.init(bitPattern:)), as: UTF8.self)
            let parent = prefix
            let targetPath = normalizeTemporaryPath(
                URL(fileURLWithPath: target.hasPrefix("/") ? target : (parent == "/" ? "/\(target)" : "\(parent)/\(target)"))
                    .standardizedFileURL.path
            )
            var targetInfo = stat()
            guard targetPath.withCString({ lstat($0, &targetInfo) == 0 }) else {
                return .failure(IsolatedWorkspaceRootError(message: "符号链接目标不存在：\(path)"))
            }
            let remainder = components[(index + 1)...].joined(separator: "/")
            current = normalizeTemporaryPath(
                URL(fileURLWithPath: remainder.isEmpty ? targetPath : "\(targetPath)/\(remainder)")
                    .standardizedFileURL.path
            )
            replaced = true
            break
        }
        if !replaced { return .success(normalizeTemporaryPath(current)) }
    }
    return .failure(IsolatedWorkspaceRootError(message: "符号链接层数超过 32 层：\(path)"))
}

private func pathsOverlap(_ first: String, _ second: String) -> Bool {
    if pathsOverlapExactly(first, second) { return true }
    return pathsOverlapExactly(normalizeComparisonPath(first), normalizeComparisonPath(second))
}

private func pathsOverlapExactly(_ first: String, _ second: String) -> Bool {
    if first == "/" || second == "/" { return true }
    return first == second || first.hasPrefix(second + "/") || second.hasPrefix(first + "/")
}

private func normalizeComparisonPath(_ path: String) -> String {
    normalizeTemporaryPath(path).precomposedStringWithCanonicalMapping.lowercased()
}

private struct FileIdentity: Hashable {
    let device: UInt64
    let inode: UInt64
}

private func identityPathsOverlap(_ candidate: String, _ protected: String) -> Bool {
    let candidateIdentities = candidatePathIdentities(candidate)
    guard !candidateIdentities.isEmpty else { return false }
    let protectedIdentities = existingPathIdentities(protected)
    return !candidateIdentities.isDisjoint(with: protectedIdentities)
}

private func candidatePathIdentities(_ path: String) -> Set<FileIdentity> {
    var identities = Set<FileIdentity>()
    if let identity = statIdentity(path) {
        identities.insert(identity)
    }
    for prefix in pathPrefixes(path) {
        guard isSymbolicLink(prefix), let identity = statIdentity(prefix) else { continue }
        identities.insert(identity)
    }
    return identities
}

private func existingPathIdentities(_ path: String) -> Set<FileIdentity> {
    Set(pathPrefixes(path).compactMap(statIdentity))
}

private func pathPrefixes(_ path: String) -> [String] {
    let standardized = normalizeTemporaryPath(URL(fileURLWithPath: path).standardizedFileURL.path)
    let components = standardized.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    var prefix = "/"
    var prefixes = [prefix]
    for component in components {
        prefix = prefix == "/" ? "/\(component)" : "\(prefix)/\(component)"
        prefixes.append(prefix)
    }
    return prefixes
}

private func isSymbolicLink(_ path: String) -> Bool {
    var info = stat()
    guard path.withCString({ lstat($0, &info) }) == 0 else { return false }
    return (info.st_mode & S_IFMT) == S_IFLNK
}

private func statIdentity(_ path: String) -> FileIdentity? {
    var info = stat()
    guard path.withCString({ cstr in stat(cstr, &info) }) == 0 else { return nil }
    return FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
}

/// The three 3.1 locations share one lstat-based compatibility rule.  This file deliberately does not resolve
/// symlinks through FileManager so an old application can keep using the compatibility link.
struct DataLocationResolution: Sendable {
    let url: URL
    let conflict: Bool
    let warning: String?
}

enum DataLocations {
    enum Kind { case main, budget, sidecar }
    static let legacyMainDirectoryName = "MediaWorkbench"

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
            oldName = legacyMainDirectoryName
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
            if count >= 0 { target = String(decoding: bytes.prefix(Int(count)).map(UInt8.init(bitPattern:)), as: UTF8.self) }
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
