import Darwin
import Foundation

extension AppDelegate {
    @MainActor
    static func checkDataDirectoryMigration() throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("inchwise-migration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        let fm = FileManager.default
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        let oldMain = support.appendingPathComponent("MediaWorkbench", isDirectory: true)
        let oldBudget = support.appendingPathComponent("CutLoomBudget", isDirectory: true)
        let oldSidecar = support.appendingPathComponent("CutLoomSidecar", isDirectory: true)
        try fm.createDirectory(at: oldMain, withIntermediateDirectories: true)
        try Data("state".utf8).write(to: oldMain.appendingPathComponent("state.json"))
        try fm.createDirectory(at: oldBudget, withIntermediateDirectories: true)
        try fm.createDirectory(at: oldSidecar.appendingPathComponent("profiles/modian", isDirectory: true), withIntermediateDirectories: true)
        let probe = MigrationProbe()
        _ = DataDirectoryMigrator.run(support: support, currentPID: getpid(), probe: probe)
        let main = support.appendingPathComponent("Inchwise", isDirectory: true)
        guard fm.fileExists(atPath: main.appendingPathComponent("state.json").path),
              readlink(oldMain) == "Inchwise",
              readlink(oldBudget) == "Inchwise/budget",
              readlink(oldSidecar) == "Inchwise/sidecar" else {
            throw NSError(domain: "InchwiseSelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "三步迁移或相对链接失败"])
        }
        _ = DataDirectoryMigrator.run(support: support, currentPID: getpid(), probe: probe)

        let guarded = support.appendingPathComponent("guarded", isDirectory: true)
        try fm.createDirectory(at: guarded.appendingPathComponent("MediaWorkbench", isDirectory: true), withIntermediateDirectories: true)
        let guardedNew = guarded.appendingPathComponent("Inchwise", isDirectory: true)
        try fm.createDirectory(at: guardedNew, withIntermediateDirectories: true)
        _ = DataDirectoryMigrator.run(support: guarded, currentPID: getpid(), probe: probe)
        guard fm.fileExists(atPath: guarded.appendingPathComponent("MediaWorkbench").path) else {
            throw NSError(domain: "InchwiseSelfTest", code: 2, userInfo: [NSLocalizedDescriptionKey: "目标已存在时覆盖了旧目录"])
        }

        let blocked = support.appendingPathComponent("blocked", isDirectory: true)
        let blockedOld = blocked.appendingPathComponent("MediaWorkbench", isDirectory: true)
        try fm.createDirectory(at: blockedOld, withIntermediateDirectories: true)
        _ = DataDirectoryMigrator.run(support: blocked, currentPID: getpid(), probe: MigrationProbe(hasOtherNativeProcess: { true }))
        guard fm.fileExists(atPath: blockedOld.path), !fm.fileExists(atPath: blocked.appendingPathComponent("Inchwise").path) else {
            throw NSError(domain: "InchwiseSelfTest", code: 3, userInfo: [NSLocalizedDescriptionKey: "前置条件不满足时发生了改动"])
        }

        let crash = support.appendingPathComponent("crash", isDirectory: true)
        let crashNew = crash.appendingPathComponent("Inchwise", isDirectory: true)
        try fm.createDirectory(at: crashNew, withIntermediateDirectories: true)
        try Data("state".utf8).write(to: crashNew.appendingPathComponent("state.json"))
        var st = stat(); _ = crashNew.path.withCString { lstat($0, &st) }
        let log: [[String: Any]] = [["step": "main", "source": crash.appendingPathComponent("MediaWorkbench").path,
                                     "target": crashNew.path, "targetInode": UInt64(st.st_ino), "result": "renamed"]]
        try JSONSerialization.data(withJSONObject: log).write(to: crash.appendingPathComponent("Inchwise-migration.json"))
        _ = DataDirectoryMigrator.run(support: crash, currentPID: getpid(), probe: probe)
        guard readlink(crash.appendingPathComponent("MediaWorkbench")) == "Inchwise" else {
            throw NSError(domain: "InchwiseSelfTest", code: 4, userInfo: [NSLocalizedDescriptionKey: "崩溃恢复没有补建链接"])
        }

        let oldOnly = support.appendingPathComponent("old-only", isDirectory: true)
        let oldOnlyDir = oldOnly.appendingPathComponent("MediaWorkbench", isDirectory: true)
        try fm.createDirectory(at: oldOnlyDir, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: oldOnlyDir.appendingPathComponent("state.json"))
        guard DataLocations.main(support: oldOnly).url == oldOnlyDir else { throw NSError(domain: "InchwiseSelfTest", code: 5) }
        let both = support.appendingPathComponent("both", isDirectory: true)
        try fm.createDirectory(at: both.appendingPathComponent("MediaWorkbench"), withIntermediateDirectories: true)
        try fm.createDirectory(at: both.appendingPathComponent("Inchwise"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: both.appendingPathComponent("Inchwise/state.json"))
        guard DataLocations.main(support: both).url.lastPathComponent == "Inchwise", DataLocations.main(support: both).conflict else {
            throw NSError(domain: "InchwiseSelfTest", code: 6)
        }
        let target = support.appendingPathComponent("target", isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let linkedOld = support.appendingPathComponent("MediaWorkbench")
        try? fm.removeItem(at: linkedOld)
        try fm.createSymbolicLink(atPath: linkedOld.path, withDestinationPath: "Inchwise")
        guard DataLocations.main(support: support).url == main else { throw NSError(domain: "InchwiseSelfTest", code: 7) }

        let chromeBlocked = support.appendingPathComponent("chrome-blocked", isDirectory: true)
        try fm.createDirectory(at: chromeBlocked.appendingPathComponent("MediaWorkbench"), withIntermediateDirectories: true)
        try fm.createDirectory(at: chromeBlocked.appendingPathComponent("CutLoomBudget"), withIntermediateDirectories: true)
        try fm.createDirectory(at: chromeBlocked.appendingPathComponent("CutLoomSidecar"), withIntermediateDirectories: true)
        let chromeReport = DataDirectoryMigrator.run(support: chromeBlocked, currentPID: getpid(), probe: MigrationProbe(chromeInUse: { true }))
        guard fm.fileExists(atPath: chromeBlocked.appendingPathComponent("Inchwise").path),
              readlink(chromeBlocked.appendingPathComponent("MediaWorkbench")) == "Inchwise",
              fm.fileExists(atPath: chromeBlocked.appendingPathComponent("Inchwise/budget").path),
              fm.fileExists(atPath: chromeBlocked.appendingPathComponent("CutLoomSidecar").path),
              !fm.fileExists(atPath: chromeBlocked.appendingPathComponent("Inchwise/sidecar").path),
              chromeReport.steps.contains("sidecar: skipped (Chrome in use)") else {
            throw NSError(domain: "InchwiseSelfTest", code: 8, userInfo: [NSLocalizedDescriptionKey: "Chrome 使用时迁移范围错误"])
        }

        let migrationLocked = support.appendingPathComponent("migration-locked", isDirectory: true)
        try fm.createDirectory(at: migrationLocked.appendingPathComponent("MediaWorkbench"), withIntermediateDirectories: true)
        let migrationLock = open(migrationLocked.appendingPathComponent(".inchwise-migration.lock").path, O_CREAT | O_RDWR, 0o600)
        guard migrationLock >= 0, flock(migrationLock, LOCK_EX | LOCK_NB) == 0 else { throw NSError(domain: "InchwiseSelfTest", code: 9) }
        _ = DataDirectoryMigrator.run(support: migrationLocked, currentPID: getpid(), probe: probe)
        flock(migrationLock, LOCK_UN)
        close(migrationLock)
        guard fm.fileExists(atPath: migrationLocked.appendingPathComponent("MediaWorkbench").path),
              !fm.fileExists(atPath: migrationLocked.appendingPathComponent("Inchwise").path) else {
            throw NSError(domain: "InchwiseSelfTest", code: 10, userInfo: [NSLocalizedDescriptionKey: "迁移锁占用时发生了改动"])
        }

        let stateBlocked = support.appendingPathComponent("state-blocked", isDirectory: true)
        try fm.createDirectory(at: stateBlocked.appendingPathComponent("MediaWorkbench"), withIntermediateDirectories: true)
        _ = DataDirectoryMigrator.run(support: stateBlocked, currentPID: getpid(), probe: MigrationProbe(stateLockInUse: { true }))
        guard fm.fileExists(atPath: stateBlocked.appendingPathComponent("MediaWorkbench").path),
              !fm.fileExists(atPath: stateBlocked.appendingPathComponent("Inchwise").path) else {
            throw NSError(domain: "InchwiseSelfTest", code: 11, userInfo: [NSLocalizedDescriptionKey: "state lock 占用时发生了改动"])
        }

        let stateProbe = support.appendingPathComponent("state-probe", isDirectory: true)
        let stateProbeMain = stateProbe.appendingPathComponent("MediaWorkbench", isDirectory: true)
        try fm.createDirectory(at: stateProbeMain, withIntermediateDirectories: true)
        let currentStart = MigrationProbe.processStart(getpid())!
        try Data("pid=\(getpid())\nstart=\(currentStart)\n".utf8).write(to: stateProbeMain.appendingPathComponent("state.lock"))
        guard MigrationProbe.stateLockIsHeld(in: stateProbe) else { throw NSError(domain: "InchwiseSelfTest", code: 12) }
        try Data("pid=999999\nstart=dead\n".utf8).write(to: stateProbeMain.appendingPathComponent("state.lock"))
        guard !MigrationProbe.stateLockIsHeld(in: stateProbe) else { throw NSError(domain: "InchwiseSelfTest", code: 13) }

        let mismatchedLog = support.appendingPathComponent("mismatched-log", isDirectory: true)
        let mismatchedTarget = mismatchedLog.appendingPathComponent("Inchwise", isDirectory: true)
        try fm.createDirectory(at: mismatchedTarget, withIntermediateDirectories: true)
        let mismatchedEntry: [[String: Any]] = [["step": "main", "source": mismatchedLog.appendingPathComponent("MediaWorkbench").path,
                                                  "target": mismatchedTarget.path, "targetInode": UInt64(1), "result": "renamed"]]
        try JSONSerialization.data(withJSONObject: mismatchedEntry).write(to: mismatchedLog.appendingPathComponent("Inchwise-migration.json"))
        _ = DataDirectoryMigrator.run(support: mismatchedLog, currentPID: getpid(), probe: probe)
        guard !fm.fileExists(atPath: mismatchedLog.appendingPathComponent("MediaWorkbench").path),
              !fm.fileExists(atPath: mismatchedLog.appendingPathComponent(".inchwise-migration.lock").path) else {
            throw NSError(domain: "InchwiseSelfTest", code: 14, userInfo: [NSLocalizedDescriptionKey: "日志 inode 不匹配时创建了链接或锁"])
        }

        let wrongLink = support.appendingPathComponent("wrong-link", isDirectory: true)
        let wrongOld = wrongLink.appendingPathComponent("MediaWorkbench")
        try fm.createDirectory(at: wrongLink.appendingPathComponent("elsewhere"), withIntermediateDirectories: true)
        try fm.createDirectory(at: wrongLink, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: wrongOld.path, withDestinationPath: "elsewhere")
        let wrongResolution = DataLocations.main(support: wrongLink)
        guard wrongResolution.conflict, wrongResolution.url.lastPathComponent == "Inchwise", readlink(wrongOld) == "elsewhere" else {
            throw NSError(domain: "InchwiseSelfTest", code: 15, userInfo: [NSLocalizedDescriptionKey: "错误旧链接被修改"])
        }

        let budgetConflict = support.appendingPathComponent("budget-conflict", isDirectory: true)
        try fm.createDirectory(at: budgetConflict.appendingPathComponent("CutLoomBudget"), withIntermediateDirectories: true)
        try fm.createDirectory(at: budgetConflict.appendingPathComponent("Inchwise/budget"), withIntermediateDirectories: true)
        do {
            _ = try FollowerAPI.budgetRootForRequest(support: budgetConflict)
            throw NSError(domain: "InchwiseSelfTest", code: 16, userInfo: [NSLocalizedDescriptionKey: "额度冲突未阻止请求"])
        } catch let error as IntegrationError {
            guard error.localizedDescription.contains("CutLoomBudget"), error.localizedDescription.contains("Inchwise/budget") else { throw error }
        }
        let budgetSingle = support.appendingPathComponent("budget-single", isDirectory: true)
        try fm.createDirectory(at: budgetSingle.appendingPathComponent("Inchwise/budget"), withIntermediateDirectories: true)
        guard try FollowerAPI.budgetRootForRequest(support: budgetSingle).path.hasSuffix("Inchwise/budget") else {
            throw NSError(domain: "InchwiseSelfTest", code: 17)
        }

        let noData = support.appendingPathComponent("no-data", isDirectory: true)
        try fm.createDirectory(at: noData, withIntermediateDirectories: true)
        _ = DataDirectoryMigrator.run(support: noData, currentPID: getpid(), probe: probe)
        guard !fm.fileExists(atPath: noData.appendingPathComponent(".inchwise-migration.lock").path),
              !fm.fileExists(atPath: noData.appendingPathComponent("Inchwise-migration.json").path) else {
            throw NSError(domain: "InchwiseSelfTest", code: 18, userInfo: [NSLocalizedDescriptionKey: "没有旧数据时创建了迁移文件"])
        }

        try Data("same inode".utf8).write(to: linkedOld.appendingPathComponent("state.json"))
        guard try Data(contentsOf: main.appendingPathComponent("state.json")) == Data(contentsOf: linkedOld.appendingPathComponent("state.json")) else {
            throw NSError(domain: "InchwiseSelfTest", code: 19, userInfo: [NSLocalizedDescriptionKey: "旧路径写入后新路径不可读"])
        }
        let processes: [(pid: pid_t, path: String)] = [
            (7, "/Applications/Inchwise.app/Contents/MacOS/Inchwise"),
            (42, "/Applications/Inchwise.app/Contents/MacOS/Inchwise"),
            (43, "/usr/bin/other"),
        ]
        guard MigrationProbe.otherNativeProcessExists(processes: processes, currentPID: 7),
              !MigrationProbe.isOtherNativeProcess(pid: 7, path: processes[0].path, currentPID: 7),
              !MigrationProbe.isOtherNativeProcess(pid: 43, path: processes[2].path, currentPID: 7) else {
            throw NSError(domain: "InchwiseSelfTest", code: 20, userInfo: [NSLocalizedDescriptionKey: "进程扫描筛选错误"])
        }

        // A renamed copy of the app is still the app: it is recognised by its bundle id, not its folder name.
        let renamedApp = support.appendingPathComponent("renamed/积微.app/Contents", isDirectory: true)
        try fm.createDirectory(at: renamedApp.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try (["CFBundleIdentifier": "local.cutloom.native"] as NSDictionary).write(to: renamedApp.appendingPathComponent("Info.plist"))
        let otherApp = support.appendingPathComponent("renamed/Other.app/Contents", isDirectory: true)
        try fm.createDirectory(at: otherApp.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try (["CFBundleIdentifier": "com.example.other"] as NSDictionary).write(to: otherApp.appendingPathComponent("Info.plist"))
        guard MigrationProbe.isOtherNativeProcess(pid: 50, path: renamedApp.path + "/MacOS/积微", currentPID: 7),
              !MigrationProbe.isOtherNativeProcess(pid: 51, path: otherApp.path + "/MacOS/Other", currentPID: 7) else {
            throw NSError(domain: "InchwiseSelfTest", code: 21, userInfo: [NSLocalizedDescriptionKey: "改了名的积微没有按 bundle id 认出来"])
        }

        // Budget and profiles never move while Inchwise is missing or is a link: no empty Inchwise appears next to an
        // unmoved MediaWorkbench, and nothing is moved through a link out of Application Support.
        for (name, makeMain) in [("budget-no-main", { (_: URL) in }),
                                 ("budget-linked-main", { (s: URL) in
                                     let outside = s.appendingPathComponent("outside", isDirectory: true)
                                     try? fm.createDirectory(at: outside, withIntermediateDirectories: true)
                                     try? fm.createSymbolicLink(atPath: s.appendingPathComponent("Inchwise").path, withDestinationPath: "outside")
                                 })] {
            let caseDir = support.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: caseDir.appendingPathComponent("CutLoomBudget"), withIntermediateDirectories: true)
            try fm.createDirectory(at: caseDir.appendingPathComponent("CutLoomSidecar/profiles/modian"), withIntermediateDirectories: true)
            makeMain(caseDir)
            _ = DataDirectoryMigrator.run(support: caseDir, currentPID: getpid(), probe: probe)
            var st = stat()
            guard lstat(caseDir.appendingPathComponent("CutLoomBudget").path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR,
                  lstat(caseDir.appendingPathComponent("CutLoomSidecar").path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR,
                  !fm.fileExists(atPath: caseDir.appendingPathComponent("outside/budget").path),
                  name != "budget-no-main" || lstat(caseDir.appendingPathComponent("Inchwise").path, &st) != 0 else {
                throw NSError(domain: "InchwiseSelfTest", code: 22, userInfo: [NSLocalizedDescriptionKey: "\(name)：主数据不是真目录时搬了额度或 Chrome 资料"])
            }
        }

        // Inchwise as a link to a folder that has its own budget/: the count must not be read or written there.
        let linkedParent = support.appendingPathComponent("linked-parent", isDirectory: true)
        try fm.createDirectory(at: linkedParent.appendingPathComponent("outside/budget"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: linkedParent.appendingPathComponent("Inchwise").path, withDestinationPath: "outside")
        guard DataLocations.budget(support: linkedParent).conflict,
              (try? FollowerAPI.budgetRootForRequest(support: linkedParent)) == nil,
              DataLocations.sidecar(support: linkedParent).conflict else {
            throw NSError(domain: "InchwiseSelfTest", code: 23, userInfo: [NSLocalizedDescriptionKey: "Inchwise 是外指链接时额度没有暂停"])
        }
        // …while an unmoved CutLoomBudget next to it keeps counting where it always did.
        let unmovedBudget = linkedParent.appendingPathComponent("CutLoomBudget", isDirectory: true)
        try fm.createDirectory(at: unmovedBudget, withIntermediateDirectories: true)
        guard let kept = try? FollowerAPI.budgetRootForRequest(support: linkedParent), kept.path == unmovedBudget.path else {
            throw NSError(domain: "InchwiseSelfTest", code: 24, userInfo: [NSLocalizedDescriptionKey: "Inchwise 是外指链接时没有继续用旧额度目录"])
        }
    }

    private static func readlink(_ url: URL) -> String? {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = url.path.withCString { Darwin.readlink($0, &bytes, bytes.count - 1) }
        return count >= 0 ? String(decoding: bytes.prefix(Int(count)), as: UTF8.self) : nil
    }
}
