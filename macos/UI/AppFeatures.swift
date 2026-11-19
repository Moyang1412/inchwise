import Foundation

/// 化繁为简: the app shows 今天 · 排期 · 复盘 · 账号. The older creation pages (创作台, 审片) and the item-based
/// 排期 / 复盘 stay in the code and come back with 设置 › 高级 › 显示创作台与审片.
enum AppFeatures {
    static let legacyCreationKey = "CutLoom.showsLegacyCreation"
    /// Self-tests pin this so they never read or write the user's real preferences.
    nonisolated(unsafe) static var legacyOverride: Bool?

    static var showsLegacyCreation: Bool {
        legacyOverride ?? UserDefaults.standard.bool(forKey: legacyCreationKey)
    }

    static var visibleModes: [WorkspaceMode] {
        showsLegacyCreation ? WorkspaceMode.allCases : [.inbox, .schedule, .insights, .accounts]
    }
}

extension Notification.Name {
    static let appFeaturesDidChange = Notification.Name("CutLoom.appFeaturesDidChange")
}
