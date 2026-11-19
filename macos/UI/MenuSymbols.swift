import AppKit

/// SF Symbols for the main menu and context menus (macOS 26 menu style). Standard AppKit actions
/// (cut / copy / paste / undo …) already get system icons, so only our own commands are listed.
/// Keep one symbol per meaning: the same command uses the same icon in every menu.
enum MenuSymbols {
    static let byTitle: [String: String] = [
        // 积微
        "关于积微": "info.circle",
        "服务设置…": "gearshape",
        "设置…": "gearshape",
        "粉丝走势设置": "chart.line.uptrend.xyaxis",
        "在菜单栏显示涨粉": "menubar.arrow.up.rectangle",
        // 文件
        "新建选题": "square.and.pencil",
        "快速记一笔": "bolt",
        "立即保存": "square.and.arrow.down",
        "搜索内容": "magnifyingglass",
        "删除选中条目": "trash",
        "创建整库备份": "externaldrive.badge.plus",
        "从最近备份恢复整库…": "clock.arrow.circlepath",
        // 工作区
        "上一条内容": "chevron.up",
        "下一条内容": "chevron.down",
        "打开口播提词器": "text.alignleft",
        "仅优化前 5 秒钩子": "wand.and.stars",
        "命令面板": "command",
        "显示 / 隐藏导航栏": "sidebar.left",
        "显示 / 隐藏内容列表": "list.bullet",
        "显示 / 隐藏检查器": "sidebar.right",
        // 显示
        "内容列表": "list.bullet",
        "封面墙": "square.grid.2x2",
        "批量补封面": "photo.stack",
        "放大正文字号": "textformat.size.larger",
        "缩小正文字号": "textformat.size.smaller",
        "还原正文字号": "textformat.size",
        "显示时间刻度": "ruler",
        "专注写作": "scope",
        "专注时打字机滚动": "text.line.first.and.arrowtriangle.forward",
        // 创作工具
        "AI 与数据工具…": "sparkles",
        "TikHub 作品查询…": "magnifyingglass.circle",
        // 列表右键
        "在「创作台」中打开": "pencil.line",
        "在「审片」中打开": "film",
        "复制标题": "textformat",
        "复制条目": "plus.square.on.square",
        "移到状态": "flag",
        "删除此条目": "trash",
        "内容列表显示方式": "rectangle.grid.1x2",
        "推进到下一步": "arrow.right.circle",
        "快速预览": "eye",
    ]

    /// Workspace switcher items carry the same icons as the sidebar.
    static func symbol(forWorkspaceTitle title: String) -> String? {
        switch title {
        case "今天": return "sun.max"
        case "创作台": return "pencil.line"
        case "审片": return "film"
        case "排期": return "calendar"
        case "复盘": return "chart.line.uptrend.xyaxis"
        case "账号": return "person.2"
        default: return nil
        }
    }

    /// Walks a menu tree and fills in images for known titles. Items that already have an image keep it.
    static func apply(to menu: NSMenu) {
        for item in menu.items where !item.isSeparatorItem {
            // Workspace icons only on the ⌘1…⌘6 switcher, not on stage names that share a title (移到状态 › 审片).
            let workspace = Int(item.keyEquivalent) != nil ? symbol(forWorkspaceTitle: item.title) : nil
            if item.image == nil, let name = byTitle[item.title] ?? workspace {
                item.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            }
            if let submenu = item.submenu { apply(to: submenu) }
        }
    }
}
