import Foundation

struct SystemHealth: Equatable {
    enum Level: String { case ok, attention, off }
    enum SidecarState { case notInstalled, ready, widgetRunning }

    struct Signal: Equatable {
        let id: String
        let level: Level
        let title: String
        let detail: String
        let help: String
    }

    let signals: [Signal]
}

extension WorkspaceStore {
    private static let healthRecentDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    func systemHealth(now: Date = Date()) -> SystemHealth {
        systemHealth(now: now, tikHubSource: {
            guard integrationCredentials.usesKeychain else { return .isolated }
            return integrationCredentials.configurationSource(for: .tikHub)
        }, sidecarState: systemHealthSidecarState)
    }

    func systemHealth(
        now: Date, tikHubSource: () -> IntegrationCredentials.Source, sidecarState: SystemHealth.SidecarState
    ) -> SystemHealth {
        let index = accountSnapshotIndex
        return SystemHealth(signals: [
            followersHealth(day: ReleaseEvidence.day(now), snapshots: index.activeByAccount),
            tikHubHealth(source: cachedTikHubSource(read: tikHubSource)),
            sidecarHealth(state: sidecarState),
            pendingHealth(snapshotCounts: index.pendingCounts)
        ])
    }

    private func followersHealth(day: String, snapshots: [String: [AccountSnapshotRecord]]) -> SystemHealth.Signal {
        var enabledCount = 0
        var updatedCount = 0
        var recent: (day: String, date: Date)?
        for account in accounts where account.enabled {
            enabledCount += 1
            guard let active = snapshots[account.id] else { continue }
            for snapshot in active.reversed() where snapshot.date <= day {
                if snapshot.date == day {
                    updatedCount += 1
                    break
                }
                if let recent, snapshot.date <= recent.day { break }
                if snapshot.date.utf8.count == 10, let date = ReleaseEvidence.date(snapshot.date),
                   ReleaseEvidence.day(date) == snapshot.date {
                    recent = (snapshot.date, date)
                    break
                }
            }
        }

        let level: SystemHealth.Level
        let detail: String
        let help: String
        if updatedCount > 0 && updatedCount == enabledCount {
            (level, detail, help) = (.ok, "今天已更新", "所有启用账号今天都有生效快照，可在粉丝页查看数据。")
        } else if updatedCount > 0 {
            (level, detail, help) = (.attention, "今天 \(updatedCount)/\(enabledCount) 个账号已更新",
                                     "部分启用账号今天还没有生效快照，可在粉丝页检查并更新缺失数据。")
        } else if let recent {
            let date = Self.healthRecentDayFormatter.string(from: recent.date)
            (level, detail, help) = (.attention, "最近 \(date)", "启用账号最近的生效快照早于今天，可在粉丝页更新数据。")
        } else {
            (level, detail, help) = (.off, "还没有数据", "启用账号还没有可用的生效快照，可在粉丝页更新或导入数据。")
        }
        return SystemHealth.Signal(id: "followers", level: level, title: "粉丝数据", detail: detail, help: help)
    }

    private func cachedTikHubSource(read: () -> IntegrationCredentials.Source) -> IntegrationCredentials.Source {
        if let cache = systemHealthTikHubCache, cache.revision == snapshot.revision { return cache.source }
        let source = read()
        systemHealthTikHubCache = (snapshot.revision, source)
        DispatchQueue.main.async { [weak self] in self?.systemHealthTikHubCache = nil }
        return source
    }

    private func tikHubHealth(source: IntegrationCredentials.Source) -> SystemHealth.Signal {
        let level: SystemHealth.Level
        let detail: String
        let action: String
        switch source {
        case .environment, .keychain:
            (level, detail, action) = (.ok, "已配置", "可在设置中查看配置。")
        case .unconfigured:
            (level, detail, action) = (.attention, "未配置", "可在设置中添加密钥。")
        case .keychainUnreadable:
            (level, detail, action) = (.attention, "钥匙串不可读", "请解锁登录钥匙串后再检查。")
        case .isolated:
            (level, detail, action) = (.off, "独立工作区", "可在主工作区查看配置。")
        }
        return SystemHealth.Signal(id: "tikhub", level: level, title: "TikHub", detail: detail,
                                   help: "只看本机是否保存了密钥，未联网验证，\(action)")
    }

    private func sidecarHealth(state: SystemHealth.SidecarState) -> SystemHealth.Signal {
        let level: SystemHealth.Level
        let detail: String
        let help: String
        switch state {
        case .notInstalled:
            (level, detail, help) = (.off, "未安装", "找不到浏览器助手的程序目录（sidecar），请在「账号 › 浏览器助手」里检查。")
        case .ready:
            (level, detail, help) = (.ok, "就绪", "浏览器助手已就绪，可在「账号 › 浏览器助手」里登录各平台或启动小组件网关。")
        case .widgetRunning:
            (level, detail, help) = (.ok, "小组件运行中", "浏览器助手的小组件网关正在运行，可在「账号 › 浏览器助手」里管理。")
        }
        return SystemHealth.Signal(id: "sidecar", level: level, title: "浏览器助手", detail: detail, help: help)
    }

    private func pendingHealth(snapshotCounts: [String: Int]) -> SystemHealth.Signal {
        guard let proposalCount = try? pendingInboxProposalCount() else {
            return SystemHealth.Signal(id: "pending", level: .off, title: "待审", detail: "提议收件箱不可读",
                                       help: "当前无法读取提议收件箱，请检查工作区目录权限后重试。")
        }
        let count = snapshotCounts.values.reduce(proposalCount, +)
        return SystemHealth.Signal(id: "pending", level: count == 0 ? .ok : .attention, title: "待审",
                                   detail: count == 0 ? "没有待审" : "\(count) 条待审",
                                   help: count == 0 ? "目前没有待确认的账号快照或收件箱提议。"
                                       : "此处合计待确认的账号快照和收件箱提议，可前往各自的待审列表处理。")
    }
}
