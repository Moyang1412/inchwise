import Foundation

struct AccountAgentPayloadItem: Equatable {
    let accountId: String
    let date: String
    let followers: Int
    let views: Int?
    let likes: Int?
    let works: Int?
    let source: String
    let submittedAt: String
}

struct AccountDryRunRow: Equatable {
    let accountId: String
    let date: String
    let followers: Int
    let views: Int?
    let likes: Int?
    let works: Int?
    let source: String
    let existingFollowers: Int?
    let existingSource: String?

    func toDict() -> [String: Any] {
        var out: [String: Any] = [
            "accountId": accountId,
            "date": date,
            "followers": followers,
            "source": source,
        ]
        if let views { out["views"] = views }
        if let likes { out["likes"] = likes }
        if let works { out["works"] = works }
        if let existingFollowers { out["existingFollowers"] = existingFollowers }
        if let existingSource, !existingSource.isEmpty { out["existingSource"] = existingSource }
        return out
    }
}

struct AccountDryRunReport: Equatable {
    let source: String
    let willInsert: [AccountDryRunRow]
    let willOverwrite: [AccountDryRunRow]
}

extension WorkspaceStore {
    // MARK: - JSON Agent Validation & Preview (ACC-6)

    func parseAccountAgentJSON(
        data: Data,
        defaultAccountID: String? = nil,
        defaultSource: String? = nil,
        requireAgentPrefix: Bool = true
    ) -> Result<[AccountAgentPayloadItem], AccountInputError> {
        guard !data.isEmpty else {
            return .failure(.message("JSON 文件为空"))
        }
        let parsedAny: Any
        do {
            parsedAny = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            return .failure(.message("JSON 解析失败：\(error.localizedDescription)"))
        }

        var topSource = defaultSource?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var topSubmittedAt = ""
        let rawItems: [[String: Any]]

        if let rootDict = parsedAny as? [String: Any] {
            if let src = rootDict["source"] as? String, !src.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                topSource = src.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let sub = rootDict["submittedAt"] as? String {
                topSubmittedAt = sub.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let snapsAny = rootDict["snapshots"] {
                guard let snaps = snapsAny as? [[String: Any]] else {
                    return .failure(.message("snapshots 字段必须为对象数组"))
                }
                guard !snaps.isEmpty else {
                    return .failure(.message("snapshots 数组不能为空"))
                }
                rawItems = snaps
            } else {
                rawItems = [rootDict]
            }
        } else if let rootArray = parsedAny as? [[String: Any]] {
            guard !rootArray.isEmpty else {
                return .failure(.message("JSON 数组不能为空"))
            }
            rawItems = rootArray
        } else {
            return .failure(.message("JSON 顶层必须是对象或对象数组"))
        }

        let nowISO = ISO8601DateFormatter().string(from: Date())
        var validated: [AccountAgentPayloadItem] = []

        for (index, item) in rawItems.enumerated() {
            let ordinal = index + 1
            let rawAcc = (item["accountId"] as? String)
                ?? (item["account"] as? String)
                ?? defaultAccountID
                ?? ""
            let accID = rawAcc.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !accID.isEmpty, account(byID: accID) != nil else {
                let display = accID.isEmpty ? "<空>" : accID
                return .failure(.message("第 \(ordinal) 条：账号不存在或缺少 accountId（\(display)）"))
            }

            guard let rawDate = item["date"] as? String else {
                return .failure(.message("第 \(ordinal) 条：缺少必填字段 date（YYYY-MM-DD）"))
            }
            let normalizedDate: String
            switch ChineseNumberParser.normalizeDate(rawDate) {
            case .success(let val): normalizedDate = val
            case .failure(let err): return .failure(.message("第 \(ordinal) 条：\(err.localizedDescription)"))
            }

            let followers: Int
            switch parseJSONInt(item["followers"], fieldName: "粉丝数(followers)", required: true) {
            case .success(let val):
                guard let val else {
                    return .failure(.message("第 \(ordinal) 条：粉丝数(followers)不能为空"))
                }
                followers = val
            case .failure(let err):
                return .failure(.message("第 \(ordinal) 条：\(err.localizedDescription)"))
            }

            let views: Int?
            switch parseJSONInt(item["views"], fieldName: "累计播放(views)", required: false) {
            case .success(let val): views = val
            case .failure(let err): return .failure(.message("第 \(ordinal) 条：\(err.localizedDescription)"))
            }

            let likes: Int?
            switch parseJSONInt(item["likes"], fieldName: "累计获赞(likes)", required: false) {
            case .success(let val): likes = val
            case .failure(let err): return .failure(.message("第 \(ordinal) 条：\(err.localizedDescription)"))
            }

            let works: Int?
            switch parseJSONInt(item["works"], fieldName: "作品数(works)", required: false) {
            case .success(let val): works = val
            case .failure(let err): return .failure(.message("第 \(ordinal) 条：\(err.localizedDescription)"))
            }

            let itemSource = (item["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedSource = itemSource.isEmpty ? topSource : itemSource
            guard !resolvedSource.isEmpty else {
                return .failure(.message("第 \(ordinal) 条：缺少来源字段 source（例如 agent:codex）"))
            }
            if requireAgentPrefix, let agentErr = validateAgentSource(resolvedSource) {
                return .failure(.message("第 \(ordinal) 条：\(agentErr)"))
            }

            validated.append(AccountAgentPayloadItem(
                accountId: accID,
                date: normalizedDate,
                followers: followers,
                views: views,
                likes: likes,
                works: works,
                source: resolvedSource,
                submittedAt: resolvedSubmittedAt(item: item, topSubmittedAt: topSubmittedAt, fallback: nowISO)
            ))
        }

        return .success(validated)
    }

    private func resolvedSubmittedAt(item: [String: Any], topSubmittedAt: String, fallback: String) -> String {
        if let s = item["submittedAt"] as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return topSubmittedAt.isEmpty ? fallback : topSubmittedAt
    }

    func validateAgentSource(_ source: String) -> String? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("agent:") else {
            return "source 必须以 agent: 开头（例如 agent:analytics-bot），当前为「\(trimmed)」"
        }
        let name = String(trimmed.dropFirst("agent:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return "agent:<名字> 中的 Agent 名称不能为空"
        }
        return nil
    }

    private func parseJSONInt(_ raw: Any?, fieldName: String, required: Bool) -> Result<Int?, AccountInputError> {
        if raw == nil || raw is NSNull {
            return required ? .failure(.message("缺少必填字段 \(fieldName)")) : .success(nil)
        }
        if let str = raw as? String {
            return ChineseNumberParser.parseOptionalInt(str, fieldName: fieldName).flatMap { val in
                if required && val == nil {
                    return .failure(.message("\(fieldName)不能为空"))
                }
                return .success(val)
            }
        }
        if let num = raw as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .failure(.message("\(fieldName)不能为布尔值"))
            }
            let dbl = num.doubleValue
            if !dbl.isFinite || dbl < 0 {
                return .failure(.message("\(fieldName)必须为非负整数"))
            }
            if floor(dbl) != dbl {
                return .failure(.message("\(fieldName)不能包含无效小数（\(dbl)）"))
            }
            if dbl > Double(MetricCeiling.value) {
                return .failure(.message("\(fieldName)数值超出范围"))
            }
            return .success(Int(dbl))
        }
        return .failure(.message("\(fieldName)格式不支持（需整数或如 1.2万/12,345 的文本）"))
    }

    func previewAgentPayloadItems(_ items: [AccountAgentPayloadItem], defaultSource: String = "") -> AccountDryRunReport {
        var activeMap: [String: (followers: Int, source: String)] = [:]
        for snap in accountSnapshots where snap.status == AccountSnapshotStatus.active.rawValue {
            activeMap["\(snap.accountId)|\(snap.date)"] = (snap.followers, snap.source)
        }

        var willInsert: [AccountDryRunRow] = []
        var willOverwrite: [AccountDryRunRow] = []

        for item in items {
            let key = "\(item.accountId)|\(item.date)"
            let row = AccountDryRunRow(
                accountId: item.accountId,
                date: item.date,
                followers: item.followers,
                views: item.views,
                likes: item.likes,
                works: item.works,
                source: item.source,
                existingFollowers: activeMap[key]?.followers,
                existingSource: activeMap[key]?.source
            )
            if activeMap[key] != nil {
                willOverwrite.append(row)
            } else {
                willInsert.append(row)
            }
        }

        let resolvedSource = items.first?.source ?? defaultSource
        return AccountDryRunReport(source: resolvedSource, willInsert: willInsert, willOverwrite: willOverwrite)
    }
}
