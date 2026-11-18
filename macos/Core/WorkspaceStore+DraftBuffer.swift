import Foundation

struct DraftBuffer: Equatable, Codable {
    let key: String
    let text: String
    let savedAt: Date
}

extension WorkspaceStore {
    private var draftDirectory: URL { appRoot.appendingPathComponent("drafts", isDirectory: true) }

    private func draftURL(key: String) -> URL {
        draftDirectory.appendingPathComponent(hashText(key)).appendingPathExtension("json")
    }

    func writeDraftBuffer(key: String, text: String) throws {
        let buffer = DraftBuffer(key: key, text: text, savedAt: Date())
        try fileManager.createDirectory(at: draftDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        securePermissions(draftDirectory, directory: true)
        let url = draftURL(key: key)
        try JSONEncoder().encode(buffer).write(to: url, options: .atomic)
        securePermissions(url, directory: false)
    }

    func clearDraftBuffer(key: String) {
        try? fileManager.removeItem(at: draftURL(key: key))
    }

    func pendingDraftBuffers() -> [DraftBuffer] {
        let files = (try? fileManager.contentsOfDirectory(at: draftDirectory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        let decoder = JSONDecoder()
        return files.compactMap { url in
            guard url.pathExtension == "json", (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let data = try? Data(contentsOf: url), let buffer = try? decoder.decode(DraftBuffer.self, from: data),
                  url.lastPathComponent == draftURL(key: buffer.key).lastPathComponent else { return nil }
            return buffer
        }.sorted { $0.key < $1.key }
    }
}
