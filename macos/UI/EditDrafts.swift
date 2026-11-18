import AppKit

@MainActor
final class EditDrafts {
    private let store: WorkspaceStore
    private var pending: [String: String] = [:]
    private var editedKeys = Set<String>()
    private var timer: DispatchSourceTimer?

    init(store: WorkspaceStore) { self.store = store }

    func schedule(key: String, text: String) {
        editedKeys.insert(key)
        pending[key] = text
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + .milliseconds(150))
        source.setEventHandler { [weak self] in self?.flush() }
        timer = source
        source.resume()
    }

    func flush() {
        timer?.cancel()
        timer = nil
        for (key, text) in pending { try? store.writeDraftBuffer(key: key, text: text) }
        pending.removeAll()
    }

    func clear(_ key: String) {
        editedKeys.remove(key)
        pending.removeValue(forKey: key)
        store.clearDraftBuffer(key: key)
    }

    func clearIfEdited(_ key: String) {
        if editedKeys.contains(key) { clear(key) }
    }

    /// "未保存：<原因>"，去掉 store 错误里重复的「保存失败：」前缀。
    static func saveFailureText(_ error: String?) -> String {
        var reason = error ?? "无法保存更改"
        if reason.hasPrefix("保存失败：") { reason.removeFirst("保存失败：".count) }
        return "未保存：\(reason)"
    }

    static func showResult(_ success: Bool, store: WorkspaceStore, on label: NSTextField) {
        if !success {
            label.stringValue = saveFailureText(store.errorMessage)
            label.textColor = .systemRed
        } else if let warning = store.lastPersistWarning {
            label.stringValue = warning
            label.textColor = .systemOrange
        } else {
            let format = DateFormatter()
            format.dateFormat = "HH:mm:ss"
            label.stringValue = "已保存 · \(format.string(from: Date()))"
            label.textColor = .secondaryLabelColor
        }
    }
}
