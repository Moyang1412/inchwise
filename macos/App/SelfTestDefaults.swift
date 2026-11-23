import Foundation

/// Preferences for self-tests. Each test uses one fixed suite name and starts it empty. macOS keeps an empty
/// plist in ~/Library/Preferences for every suite name ever written, even after removePersistentDomain, so a fresh
/// UUID per run left thousands of files behind.
enum SelfTestDefaults {
    static func suiteName(_ test: String) -> String {
        let name = "Inchwise.SelfTest.\(test)"
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        return name
    }
}
