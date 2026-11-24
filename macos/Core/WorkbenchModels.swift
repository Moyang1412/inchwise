import Foundation

enum WorkspaceMode: Int, CaseIterable {
    case inbox = 0
    case schedule = 3
    case insights = 4
    case accounts = 5
    case benchmarks = 6

    var symbolName: String {
        switch self {
        case .inbox: return "tray.and.arrow.down"
        case .schedule: return "calendar"
        case .insights: return "chart.line.uptrend.xyaxis"
        case .accounts: return "person.crop.rectangle.stack"
        case .benchmarks: return "film.stack"
        }
    }

    var title: String {
        switch self {
        case .inbox: return "今天"
        case .schedule: return "排期"
        case .insights: return "复盘"
        case .accounts: return "账号"
        case .benchmarks: return "对标"
        }
    }

    var subtitle: String {
        switch self {
        case .inbox: return "全平台粉丝、本周变化与最近发布"
        case .schedule: return "月历上的每条作品与每天的播放"
        case .insights: return "每条作品与平常比，评论与复盘笔记"
        case .accounts: return "各平台账号、粉丝数与作品列表"
        case .benchmarks: return "对标博主、爆款视频下载与拉片拆解"
        }
    }
}

struct CoreSnapshot {
    var stateID: String
    var revision: Int
    var hash: String
}

/// A pre-3.0 content item, as far as anything still reads one: 复盘 and 排期 show its releases under its title.
struct ContentItem {
    let id: String
    let title: String
    let tags: [String]

    init(raw: [String: Any]) {
        id = raw["id"] as? String ?? UUID().uuidString
        title = raw["title"] as? String ?? ""
        tags = raw["tags"] as? [String] ?? []
    }
}
