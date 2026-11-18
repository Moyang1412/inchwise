import Foundation

extension WorkspaceStore {
    static let backupMaintenanceQueue = DispatchQueue(label: "cutloom.backup.maintenance", qos: .utility)

    func createBackup() throws -> URL {
        let backupDirectory = appRoot.appendingPathComponent("backups", isDirectory: true)
        try fileManager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        securePermissions(backupDirectory, directory: true)
        let backupURL = backupDirectory.appendingPathComponent("state-\(UUID().uuidString.lowercased()).json")
        if fileManager.fileExists(atPath: stateURL.path) {
            let stagedAt = Int(Date().timeIntervalSince1970)
            let stagingURL = backupDirectory.appendingPathComponent(".\(stagedAt)-\(backupURL.lastPathComponent)")
            defer { try? fileManager.removeItem(at: stagingURL) }
            try fileManager.copyItem(at: stateURL, to: stagingURL)
            securePermissions(stagingURL, directory: false)
            try fileManager.moveItem(at: stagingURL, to: backupURL)
        }
        return backupURL
    }

    func pruneBackups() {
        let directory = appRoot.appendingPathComponent("backups", isDirectory: true)
        Self.backupMaintenanceQueue.async {
            let manager = FileManager.default
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
            guard let files = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
            let staleStagingCutoff = Int(Date().timeIntervalSince1970) - 86_400
            let backups = files.compactMap { url -> (url: URL, date: Date, size: Int)? in
                guard url.pathExtension == "json", let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, let size = values.fileSize else { return nil }
                if url.lastPathComponent.hasPrefix(".") {
                    let parts = url.lastPathComponent.dropFirst().split(separator: "-", maxSplits: 2)
                    if parts.count == 3, parts[1] == "state", let stagedAt = Int(parts[0]), stagedAt < staleStagingCutoff {
                        try? manager.removeItem(at: url)
                    }
                    return nil
                }
                return (url, values.contentModificationDate ?? .distantPast, size)
            }.sorted { lhs, rhs in
                lhs.date == rhs.date ? lhs.url.lastPathComponent > rhs.url.lastPathComponent : lhs.date > rhs.date
            }
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            let earliest = calendar.date(byAdding: .day, value: -13, to: today) ?? today
            var representedDays = Set<Date>()
            var remaining = 200_000_000
            for (index, backup) in backups.enumerated() {
                let day = calendar.startOfDay(for: backup.date)
                if backup.size <= remaining && (index < 20 || (day >= earliest && day <= today && !representedDays.contains(day))) {
                    representedDays.insert(day)
                    remaining -= backup.size
                } else {
                    try? manager.removeItem(at: backup.url)
                }
            }
        }
    }
}
