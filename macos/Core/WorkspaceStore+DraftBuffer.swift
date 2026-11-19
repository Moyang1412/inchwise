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

    func saveConflictingEdit(itemID: String, fields: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        try writeDraftBuffer(key: "conflict:\(itemID):\(UUID().uuidString)", text: String(decoding: data, as: UTF8.self))
        for key in ["body", "audienceMyth", "coreHook"] {
            if let value = fields[key] as? String { try writeDraftBuffer(key: "item:\(itemID):\(key)", text: value) }
        }
    }

    @discardableResult
    func recoverConflictingEdit(_ draft: DraftBuffer, itemID: String) throws -> Bool {
        guard draft.key.hasPrefix("conflict:\(itemID):"),
              let row = (rawState["items"] as? [[String: Any]])?.first(where: { $0["id"] as? String == itemID }) else { return false }
        let fields = try decodeStateObject(Data(draft.text.utf8))
        let recovered = ContentItem(raw: row.merging(fields) { _, new in new })
        guard update(item: recovered) else { return false }
        clearDraftBuffer(key: draft.key)
        return true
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
