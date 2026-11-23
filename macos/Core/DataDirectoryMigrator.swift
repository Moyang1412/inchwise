import Darwin
import Foundation

private func migrationLstatExists(_ url: URL) -> Bool {
    var st = stat()
    return url.path.withCString { lstat($0, &st) == 0 }
}

func inchwiseProcessStart(_ pid: pid_t) -> String? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return "\(info.pbi_start_tvsec):\(info.pbi_start_tvusec)"
}

/// Checks that are expensive or process-specific are injected so migration tests never inspect the real Mac.
struct MigrationProbe {
    let hasOtherNativeProcess: () -> Bool
    let hasSidecarProcess: () -> Bool
    let chromeInUse: () -> Bool
    let stateLockInUse: () -> Bool

    init(hasOtherNativeProcess: @escaping () -> Bool = { false },
         hasSidecarProcess: @escaping () -> Bool = { false },
         chromeInUse: @escaping () -> Bool = { false },
         stateLockInUse: @escaping () -> Bool = { false }) {
        self.hasOtherNativeProcess = hasOtherNativeProcess
        self.hasSidecarProcess = hasSidecarProcess
        self.chromeInUse = chromeInUse
        self.stateLockInUse = stateLockInUse
    }

    static func production(currentPID: pid_t, support: URL? = nil) -> MigrationProbe {
        MigrationProbe(
            hasOtherNativeProcess: { otherNativeProcessExists(excluding: currentPID) },
            hasSidecarProcess: { processArguments().contains { $0.contains("sidecar/src/") } },
            chromeInUse: {
                [9333, 9334].contains(where: listeningOnLocalhost) || processArguments().contains {
                    $0.contains("CutLoomSidecar/profiles") || $0.contains("Inchwise/sidecar/profiles")
                } || support.map { chromeSingletonLockIsHeld(in: $0) } ?? false
            },
            stateLockInUse: { support.map { stateLockIsHeld(in: $0) } ?? false }
        )
    }

    static func otherNativeProcessExists(processes: [(pid: pid_t, path: String)], currentPID: pid_t) -> Bool {
        processes.contains { isOtherNativeProcess(pid: $0.pid, path: $0.path, currentPID: currentPID) }
    }

    static func isOtherNativeProcess(pid: pid_t, path: String, currentPID: pid_t) -> Bool {
        guard pid != currentPID else { return false }
        if path.contains("Inchwise.app/") || path.contains("CutLoom.app/") || path.contains("MediaWorkbench.app/") { return true }
        // A copy the user renamed (积微.app, Inchwise 2.app) still shares the bundle id, and with it the data.
        return bundleIdentifier(ofExecutable: path) == "local.cutloom.native"
    }

    /// The enclosing app's bundle id, read from its Info.plist; nil for anything not inside an .app.
    static func bundleIdentifier(ofExecutable path: String) -> String? {
        guard let range = path.range(of: ".app/Contents/MacOS/") else { return nil }
        let plist = String(path[..<range.lowerBound]) + ".app/Contents/Info.plist"
        return NSDictionary(contentsOfFile: plist)?["CFBundleIdentifier"] as? String
    }

    private static func otherNativeProcessExists(excluding pid: pid_t) -> Bool {
        let processes = processPaths().compactMap { processPID in processPath(processPID).map { (pid: processPID, path: $0) } }
        return otherNativeProcessExists(processes: processes, currentPID: pid)
    }

    private static func processPaths() -> [pid_t] {
        let count = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) / MemoryLayout<pid_t>.size + 1)
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(max(0, Int(bytes) / MemoryLayout<pid_t>.size)).filter { $0 > 0 }
    }

    private static func processPath(_ pid: pid_t) -> String? {
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = proc_pidpath(pid, &bytes, UInt32(bytes.count))
        guard length > 0 else { return nil }
        return String(decoding: bytes.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func processArguments() -> [String] {
        processPaths().compactMap { pid in
            var mib = [CTL_KERN, KERN_PROCARGS2, Int32(pid)]
            var size = 0
            guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var bytes = [UInt8](repeating: 0, count: size)
            guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return nil }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    private static func listeningOnLocalhost(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }

    static func stateLockIsHeld(in support: URL) -> Bool {
        [
            support.appendingPathComponent("MediaWorkbench/state.lock"),
            support.appendingPathComponent("Inchwise/state.lock"),
        ].contains { stateLockFileIsHeld(at: $0) }
    }

    private static func stateLockFileIsHeld(at lockURL: URL) -> Bool {
        guard migrationLstatExists(lockURL) else { return false }
        let lines = (try? String(contentsOf: lockURL, encoding: .utf8))?.split(whereSeparator: \.isNewline).map(String.init) ?? []
        let pidLine = lines.first { $0.hasPrefix("pid=") }
        let startLine = lines.first { $0.hasPrefix("start=") }
        if let pidLine, let owner = pid_t(String(pidLine.dropFirst(4))), owner > 0 {
            let alive = Darwin.kill(owner, 0) == 0 || errno != ESRCH
            guard alive else { return false }
            if let startLine {
                let expected = String(startLine.dropFirst(6))
                let parts = expected.split(separator: ":", omittingEmptySubsequences: false)
                let validStart = parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
                guard expected.isEmpty || validStart else {
                    return recentStateLock(lockURL)
                }
                return expected.isEmpty || processStart(owner) == expected
            }
            return true
        }
        return recentStateLock(lockURL)
    }

    static func processStart(_ pid: pid_t) -> String? {
        inchwiseProcessStart(pid)
    }

    private static func recentStateLock(_ url: URL) -> Bool {
        guard let modified = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date else { return false }
        return Date().timeIntervalSince(modified) <= 60
    }

    private static func chromeSingletonLockIsHeld(in support: URL) -> Bool {
        let roots = [
            support.appendingPathComponent("CutLoomSidecar/profiles", isDirectory: true),
            support.appendingPathComponent("Inchwise/sidecar/profiles", isDirectory: true),
        ]
        return roots.flatMap { root in ["modian", "moyang"].map { root.appendingPathComponent($0).appendingPathComponent("SingletonLock") } }
            .contains { singletonLockIsHeld(at: $0) }
    }

    private static func singletonLockIsHeld(at url: URL) -> Bool {
        guard migrationLstatExists(url) else { return false }
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let count = url.path.withCString { Darwin.readlink($0, &bytes, bytes.count - 1) }
        guard count > 0 else { return true }
        let target = String(decoding: bytes.prefix(Int(count)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard let separator = target.lastIndex(of: "-"), let pid = pid_t(String(target[target.index(after: separator)...])), pid > 0 else { return true }
        return Darwin.kill(pid, 0) == 0 || errno != ESRCH
    }
}

struct MigrationReport: Sendable {
    var steps: [String] = []
    var lockAcquired = false
}

enum DataDirectoryMigrator {
    static func run(support: URL, currentPID: pid_t, probe: MigrationProbe? = nil) -> MigrationReport {
        var report = MigrationReport()
        let probe = probe ?? .production(currentPID: currentPID, support: support)
        var log = readLog(at: support.appendingPathComponent("Inchwise-migration.json"))
        let mainOld = support.appendingPathComponent("MediaWorkbench", isDirectory: true)
        let budgetOld = support.appendingPathComponent("CutLoomBudget", isDirectory: true)
        let sidecarOld = support.appendingPathComponent("CutLoomSidecar", isDirectory: true)
        let hasOldData = [mainOld, budgetOld, sidecarOld].contains(where: isDirectory)
        guard hasOldData || hasPendingRecovery(log) else { return report }

        let lockURL = support.appendingPathComponent(".inchwise-migration.lock")
        let lock = open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { return report }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return report }
        report.lockAcquired = true
        defer { flock(lock, LOCK_UN) }
        guard !probe.hasOtherNativeProcess(), !probe.hasSidecarProcess(), !probe.stateLockInUse() else { return report }

        let recovered = recoverLinks(log: log)
        let mainNew = support.appendingPathComponent("Inchwise", isDirectory: true)
        migrateDirectory(step: "main", old: mainOld, new: mainNew, linkTarget: "Inchwise", support: support,
                         probe: probe, report: &report, log: &log) {
            lockDirectory(mainOld)
        }

        // Budget and profiles go inside Inchwise only once it is the real data folder: never create it here (that
        // would leave an empty Inchwise next to an unmoved MediaWorkbench, which reads as a conflict from then on),
        // and never follow an Inchwise symlink out of Application Support.
        guard isDirectory(mainNew), !probe.hasOtherNativeProcess(), !probe.hasSidecarProcess(), !probe.stateLockInUse() else {
            if recovered || !report.steps.isEmpty { writeLog(log, support: support) }
            return report
        }
        let budgetNew = mainNew.appendingPathComponent("budget", isDirectory: true)
        migrateDirectory(step: "budget", old: budgetOld, new: budgetNew, linkTarget: "Inchwise/budget", support: support,
                         probe: probe, report: &report, log: &log) {
            let budgetLock = budgetOld.appendingPathComponent("budget.lock")
            let fd = open(budgetLock.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
            guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                if fd >= 0 { close(fd) }
                return -1
            }
            return fd
        }

        if !probe.chromeInUse() {
            let sidecarNew = mainNew.appendingPathComponent("sidecar", isDirectory: true)
            migrateDirectory(step: "sidecar", old: sidecarOld, new: sidecarNew, linkTarget: "Inchwise/sidecar", support: support,
                             probe: probe, report: &report, log: &log) {
                lockDirectory(sidecarOld)
            }
        } else if isDirectory(sidecarOld) {
            report.steps.append("sidecar: skipped (Chrome in use)")
        }
        if recovered || !report.steps.isEmpty { writeLog(log, support: support) }
        return report
    }

    private static func migrateDirectory(step: String, old: URL, new: URL, linkTarget: String, support: URL,
                                         probe: MigrationProbe, report: inout MigrationReport,
                                         log: inout [[String: Any]], lock: () -> Int32) {
        guard isDirectory(old), !lstatExists(new) else { return }
        guard !probe.hasOtherNativeProcess(), !probe.hasSidecarProcess(), !probe.stateLockInUse() else { return }
        if step == "sidecar", probe.chromeInUse() { return }
        let lockFD = lock()
        guard lockFD >= 0 else { return }
        defer { close(lockFD) }
        guard renameExclusive(old, new) else { return }
        let inode = inodeOf(new)
        let entry: [String: Any] = ["step": step, "source": old.path, "target": new.path,
                                    "targetInode": inode, "at": ISO8601DateFormatter().string(from: Date()), "result": "renamed"]
        log.removeAll { ($0["step"] as? String) == step }
        log.append(entry)
        writeLog(log, support: support)
        if step == "main" { _ = new.path.withCString { chmod($0, 0o700) } }
        // A missing link is recovered on the next launch from the log entry above.
        let linked = !lstatExists(old) && symlink(linkTarget, old.path) == 0
        report.steps.append(linked ? "\(step): migrated" : "\(step): migrated, link pending")
    }

    private static func lockDirectory(_ url: URL) -> Int32 {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return -1 }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return -1 }
        return fd
    }

    private static func renameExclusive(_ old: URL, _ new: URL) -> Bool {
        old.path.withCString { oldPtr in new.path.withCString { newPtr in
            renamex_np(oldPtr, newPtr, UInt32(RENAME_EXCL)) == 0
        }}
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var st = stat()
        guard url.path.withCString({ lstat($0, &st) }) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    private static func lstatExists(_ url: URL) -> Bool {
        var st = stat()
        return url.path.withCString { lstat($0, &st) == 0 }
    }

    private static func inodeOf(_ url: URL) -> UInt64 {
        var st = stat()
        guard url.path.withCString({ lstat($0, &st) }) == 0 else { return 0 }
        return UInt64(st.st_ino)
    }

    private static func readLog(at url: URL) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        return object as? [[String: Any]] ?? (object as? [String: Any]).flatMap { [$0] } ?? []
    }

    private static func writeLog(_ log: [[String: Any]], support: URL) {
        let url = support.appendingPathComponent("Inchwise-migration.json")
        guard let data = try? JSONSerialization.data(withJSONObject: log, options: [.prettyPrinted, .sortedKeys]) else { return }
        let temp = support.appendingPathComponent(".Inchwise-migration.json.\(ProcessInfo.processInfo.processIdentifier).tmp")
        try? data.write(to: temp, options: .atomic)
        _ = rename(temp.path, url.path)
    }

    private static func recoverLinks(log: [[String: Any]]) -> Bool {
        var recovered = false
        for entry in log where entry["result"] as? String == "renamed" {
            guard let source = entry["source"] as? String, let target = entry["target"] as? String,
                  let expected = entry["targetInode"] as? NSNumber, inodeOf(URL(fileURLWithPath: target)) == expected.uint64Value,
                  !lstatExists(URL(fileURLWithPath: source)) else { continue }
            let link: String
            if source.hasSuffix("MediaWorkbench") { link = "Inchwise" }
            else if source.hasSuffix("CutLoomBudget") { link = "Inchwise/budget" }
            else { link = "Inchwise/sidecar" }
            if symlink(link, source) == 0 { recovered = true }
        }
        return recovered
    }

    private static func hasPendingRecovery(_ log: [[String: Any]]) -> Bool {
        log.contains { entry in
            guard entry["result"] as? String == "renamed",
                  let source = entry["source"] as? String,
                  let target = entry["target"] as? String,
                  let expected = entry["targetInode"] as? NSNumber else { return false }
            return !lstatExists(URL(fileURLWithPath: source)) && inodeOf(URL(fileURLWithPath: target)) == expected.uint64Value
        }
    }
}
