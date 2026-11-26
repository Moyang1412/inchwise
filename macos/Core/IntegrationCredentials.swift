import Darwin
import Foundation
import Security

enum IntegrationProvider: String, CaseIterable, Sendable {
    case deepSeek = "DeepSeek"
    case tikHub = "TikHub"

    var environmentKey: String {
        switch self {
        case .deepSeek: return "DEEPSEEK_API_KEY"
        case .tikHub: return "TIKHUB_API_KEY"
        }
    }

    var baseURL: URL {
        switch self {
        case .deepSeek: return URL(string: "https://api.deepseek.com")!
        case .tikHub: return URL(string: "https://api.tikhub.io")!
        }
    }
}

struct IntegrationCredentials {
    enum Source: Equatable {
        case environment, localFile, keychain, unconfigured, keychainUnreadable, isolated
    }

    let usesKeychain: Bool
    let environment: [String: String]
    private let explicitLocalFileURL: URL?

    init(usesKeychain: Bool, environment: [String: String] = ProcessInfo.processInfo.environment, localFileURL: URL? = nil) {
        self.usesKeychain = usesKeychain
        self.environment = environment
        self.explicitLocalFileURL = localFileURL
    }

    var canPersistCredentials: Bool { usesKeychain || explicitLocalFileURL != nil }

    private var localFileURL: URL? {
        if let explicitLocalFileURL { return explicitLocalFileURL }
        guard usesKeychain,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return support.appendingPathComponent("Inchwise", isDirectory: true).appendingPathComponent("credentials.json")
    }

    func source(for provider: IntegrationProvider) -> String {
        switch configurationSource(for: provider) {
        case .environment: return "通过环境变量配置"
        case .localFile: return "已保存到本机私有文件（免密）"
        case .keychain: return "已保存到钥匙串（未验证）"
        case .unconfigured: return "未配置"
        case .keychainUnreadable: return "钥匙串不可读"
        case .isolated: return "未配置（当前为独立工作区）"
        }
    }

    func configurationSource(for provider: IntegrationProvider) -> Source {
        if environmentValue(for: provider) != nil { return .environment }
        if localFileValue(for: provider) != nil { return .localFile }
        guard usesKeychain else { return explicitLocalFileURL == nil ? .isolated : .unconfigured }
        // Asks only whether the item exists (no secret is read, so macOS doesn't ask to allow access). An item gone
        // from the Keychain — deleted in 钥匙串访问, say — also stops the remembered key from being used.
        switch SecItemCopyMatching(item(for: provider) as CFDictionary, nil) {
        case errSecSuccess: return .keychain
        case errSecItemNotFound:
            Self.withKeys { $0[provider] = nil }
            return .unconfigured
        default: return .keychainUnreadable
        }
    }

    /// Keys read from (or saved to) the Keychain this launch. macOS asks before an app reads a Keychain item; asking
    /// once per launch is enough, not once per refresh. Saving or removing a key in 设置 updates it. Each read, save
    /// and removal holds the lock from the Keychain call to the update, so two at once can't leave an older key.
    nonisolated(unsafe) private static var readKeys: [IntegrationProvider: String] = [:]
    private static let readKeysLock = NSLock()
    private static func withKeys<T>(_ body: (inout [IntegrationProvider: String]) throws -> T) rethrows -> T {
        readKeysLock.lock(); defer { readKeysLock.unlock() }
        return try body(&readKeys)
    }

    func credential(for provider: IntegrationProvider) throws -> String {
        if let value = environmentValue(for: provider) { return value }
        if let local = localFileValue(for: provider) { return local }
        guard usesKeychain else { throw IntegrationError.missingKey(provider) }
        return try Self.withKeys { keys in
            if let key = keys[provider] { return key }
            var query = item(for: provider)
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            guard status != errSecItemNotFound else { throw IntegrationError.missingKey(provider) }
            try check(status)
            guard let data = result as? Data, let value = String(data: data, encoding: .utf8),
                  let key = Self.normalizedKey(value) else { throw IntegrationError.missingKey(provider) }
            keys[provider] = key
            return key
        }
    }

    /// Saves an API key. Defaults to an owner-only (`0600`) local credentials file to avoid repeated macOS Keychain
    /// password prompts across unsigned/locally-signed rebuilds; when `preferLocalFile` is false, re-creates the
    /// Keychain item (`Delete` + `Add`) so its ACL is bound cleanly to the current app signature.
    func save(_ value: String, for provider: IntegrationProvider, preferLocalFile: Bool = true) throws {
        guard canPersistCredentials else { throw IntegrationError.message("独立工作区不写入本机凭据。") }
        guard let key = Self.normalizedKey(value) else {
            throw IntegrationError.message("\(provider.rawValue) API 密钥格式不正确。请粘贴完整密钥，不带 Bearer 前缀。")
        }
        if preferLocalFile, let fileURL = localFileURL {
            try Self.withKeys { keys in
                var stored = Self.readLocalCredentials(at: fileURL) ?? [:]
                stored[provider.rawValue] = key
                try Self.writeLocalCredentials(stored, to: fileURL)
                if usesKeychain {
                    _ = SecItemDelete(item(for: provider) as CFDictionary)
                }
                keys[provider] = key
            }
            return
        }
        guard usesKeychain else { throw IntegrationError.message("独立工作区不写入本机钥匙串。") }
        let query = item(for: provider)
        let data = Data(key.utf8)
        try Self.withKeys { keys in
            if let fileURL = localFileURL, var stored = Self.readLocalCredentials(at: fileURL), stored.removeValue(forKey: provider.rawValue) != nil {
                try? Self.writeLocalCredentials(stored, to: fileURL)
            }
            // Recreate item on save so ACL ownership refreshes to the currently signed binary.
            let delStatus = SecItemDelete(query as CFDictionary)
            if delStatus != errSecSuccess && delStatus != errSecItemNotFound { try check(delStatus) }
            var attributes = query
            attributes[kSecValueData as String] = data
            attributes[kSecAttrLabel as String] = "Inchwise — \(provider.rawValue)"
            try check(SecItemAdd(attributes as CFDictionary, nil))
            keys[provider] = key
        }
    }

    /// Moves all keys currently stored in macOS Keychain into the owner-only `0600` local credentials file.
    @discardableResult
    func migrateKeychainToLocalFile() throws -> [IntegrationProvider] {
        guard usesKeychain, localFileURL != nil else { return [] }
        var migrated: [IntegrationProvider] = []
        for provider in IntegrationProvider.allCases where configurationSource(for: provider) == .keychain {
            let key = try credential(for: provider)
            try save(key, for: provider, preferLocalFile: true)
            migrated.append(provider)
        }
        return migrated
    }

    func remove(for provider: IntegrationProvider) throws {
        guard canPersistCredentials else { return }
        try Self.withKeys { keys in
            if let fileURL = localFileURL, var stored = Self.readLocalCredentials(at: fileURL),
               stored.removeValue(forKey: provider.rawValue) != nil {
                try Self.writeLocalCredentials(stored, to: fileURL)
            }
            if usesKeychain {
                let status = SecItemDelete(item(for: provider) as CFDictionary)
                if status != errSecItemNotFound { try check(status) }
            }
            keys[provider] = nil
        }
    }

    static func normalizedKey(_ value: String) -> String? {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 1024,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return key
    }

    private func environmentValue(for provider: IntegrationProvider) -> String? {
        environment[provider.environmentKey].flatMap(Self.normalizedKey)
    }

    private func localFileValue(for provider: IntegrationProvider) -> String? {
        guard let fileURL = localFileURL,
              let stored = Self.readLocalCredentials(at: fileURL) else { return nil }
        return stored[provider.rawValue].flatMap(Self.normalizedKey)
    }

    private static func readLocalCredentials(at url: URL) -> [String: String]? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == getuid(),
              (st.st_mode & 0o077) == 0,
              st.st_size >= 0 && st.st_size <= 65_536 else {
            Darwin.close(fd)
            return nil
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard let data = try? handle.readToEnd(), !data.isEmpty,
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return nil
        }
        return dict
    }

    private static func writeLocalCredentials(_ dict: [String: String], to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: NSNumber(value: 0o700)])
        var dirStat = stat()
        guard lstat(dir.path, &dirStat) == 0, (dirStat.st_mode & S_IFMT) == S_IFDIR else {
            throw IntegrationError.message("凭据目录不可用（拒绝写入符号链接）。")
        }
        if dict.isEmpty {
            if Darwin.unlink(url.path) != 0 && errno != ENOENT {
                throw IntegrationError.message("无法移除本地凭据文件（errno \(errno)）。")
            }
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(dict)
        let tmpPath = dir.appendingPathComponent(".credentials-\(UUID().uuidString).tmp").path
        let fd = Darwin.open(tmpPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            throw IntegrationError.message("无法创建本地凭据临时文件（errno \(errno)）。")
        }
        defer { _ = Darwin.unlink(tmpPath) }
        guard fchmod(fd, 0o600) == 0 else {
            Darwin.close(fd)
            throw IntegrationError.message("无法设置凭据文件 0600 权限（errno \(errno)）。")
        }
        do {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            throw IntegrationError.message("写入本地凭据文件失败：\(error.localizedDescription)")
        }
        guard Darwin.rename(tmpPath, url.path) == 0 else {
            throw IntegrationError.message("原子替换本地凭据文件失败（errno \(errno)）。")
        }
    }

    private func item(for provider: IntegrationProvider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.cutloom.native.integrations",
         kSecAttrAccount as String: provider.rawValue]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw IntegrationError.message("无法访问 macOS 钥匙串（\(status)）。请解锁登录钥匙串后重试。")
        }
    }
}
