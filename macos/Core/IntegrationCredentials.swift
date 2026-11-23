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
    enum Source {
        case environment, keychain, unconfigured, keychainUnreadable, isolated
    }

    let usesKeychain: Bool
    let environment: [String: String]

    init(usesKeychain: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.usesKeychain = usesKeychain
        self.environment = environment
    }

    func source(for provider: IntegrationProvider) -> String {
        switch configurationSource(for: provider) {
        case .environment: return "通过环境变量配置"
        case .keychain: return "已保存到钥匙串（未验证）"
        case .unconfigured: return "未配置"
        case .keychainUnreadable: return "钥匙串不可读"
        case .isolated: return "未配置（当前为独立工作区）"
        }
    }

    func configurationSource(for provider: IntegrationProvider) -> Source {
        if environmentValue(for: provider) != nil { return .environment }
        guard usesKeychain else { return .isolated }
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

    func save(_ value: String, for provider: IntegrationProvider) throws {
        guard usesKeychain else { throw IntegrationError.message("独立工作区不写入本机钥匙串。") }
        guard let key = Self.normalizedKey(value) else {
            throw IntegrationError.message("\(provider.rawValue) API 密钥格式不正确。请粘贴完整密钥，不带 Bearer 前缀。")
        }
        let query = item(for: provider)
        let data = Data(key.utf8)
        try Self.withKeys { keys in
            let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if status == errSecItemNotFound {
                var attributes = query
                attributes[kSecValueData as String] = data
                attributes[kSecAttrLabel as String] = "Inchwise — \(provider.rawValue)"
                try check(SecItemAdd(attributes as CFDictionary, nil))
            } else {
                try check(status)
            }
            keys[provider] = key
        }
    }

    func remove(for provider: IntegrationProvider) throws {
        guard usesKeychain else { return }
        try Self.withKeys { keys in
            let status = SecItemDelete(item(for: provider) as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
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
