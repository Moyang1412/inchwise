import Foundation

struct AccountCSVColumnMapping: Equatable {
    var name: String
    var platform: String
    var dateColumn: String
    var followersColumn: String
    var viewsColumn: String
    var likesColumn: String
    var worksColumn: String

    init(
        name: String,
        platform: String,
        dateColumn: String,
        followersColumn: String,
        viewsColumn: String = "",
        likesColumn: String = "",
        worksColumn: String = ""
    ) {
        self.name = name
        self.platform = platform
        self.dateColumn = dateColumn
        self.followersColumn = followersColumn
        self.viewsColumn = viewsColumn
        self.likesColumn = likesColumn
        self.worksColumn = worksColumn
    }

    init?(dict: [String: Any]) {
        guard let name = dict["name"] as? String, !name.isEmpty,
              let platform = dict["platform"] as? String, !platform.isEmpty,
              let dateColumn = dict["dateColumn"] as? String, !dateColumn.isEmpty,
              let followersColumn = dict["followersColumn"] as? String, !followersColumn.isEmpty else {
            return nil
        }
        self.name = name
        self.platform = platform
        self.dateColumn = dateColumn
        self.followersColumn = followersColumn
        self.viewsColumn = dict["viewsColumn"] as? String ?? ""
        self.likesColumn = dict["likesColumn"] as? String ?? ""
        self.worksColumn = dict["worksColumn"] as? String ?? ""
    }

    func toDict() -> [String: Any] {
        [
            "name": name,
            "platform": platform,
            "dateColumn": dateColumn,
            "followersColumn": followersColumn,
            "viewsColumn": viewsColumn,
            "likesColumn": likesColumn,
            "worksColumn": worksColumn,
        ]
    }
}

struct AccountCSVPreviewRow: Equatable {
    let lineNumber: Int
    let accountId: String
    let date: String
    let followers: Int
    let views: Int?
    let likes: Int?
    let works: Int?
    let existingFollowers: Int?
}

struct AccountCSVInvalidRow: Equatable {
    let lineNumber: Int
    let reason: String
    let rawSummary: String
}

struct AccountCSVImportPreview: Equatable {
    let accountId: String
    let platform: String
    let fileName: String
    let headers: [String]
    let willInsert: [AccountCSVPreviewRow]
    let willOverwrite: [AccountCSVPreviewRow]
    let invalidRows: [AccountCSVInvalidRow]

    var validRowsOrdered: [AccountCSVPreviewRow] {
        (willInsert + willOverwrite).sorted { $0.lineNumber < $1.lineNumber }
    }
}

extension WorkspaceStore {
    // MARK: - Account CSV Mapping & Preview Import (ACC-5)

    var savedAccountCSVMappings: [AccountCSVColumnMapping] {
        let rows = rawState["accountCsvMappings"] as? [[String: Any]] ?? []
        return rows.compactMap(AccountCSVColumnMapping.init(dict:))
    }

    func accountCSVMappings(forPlatform platform: String? = nil) -> [AccountCSVColumnMapping] {
        let all = savedAccountCSVMappings
        guard let platform, !platform.isEmpty else { return all }
        return all.filter { $0.platform == platform }
    }

    func accountCSVMapping(named name: String, platform: String? = nil) -> AccountCSVColumnMapping? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let platform, !platform.isEmpty,
           let exact = savedAccountCSVMappings.first(where: { $0.name == cleanName && $0.platform == platform }) {
            return exact
        }
        return savedAccountCSVMappings.first(where: { $0.name == cleanName })
    }

    @discardableResult
    func saveAccountCSVMapping(_ mapping: AccountCSVColumnMapping) -> Result<AccountCSVColumnMapping, AccountInputError> {
        let clean = AccountCSVColumnMapping(
            name: mapping.name.trimmingCharacters(in: .whitespacesAndNewlines),
            platform: mapping.platform.trimmingCharacters(in: .whitespacesAndNewlines),
            dateColumn: mapping.dateColumn.trimmingCharacters(in: .whitespacesAndNewlines),
            followersColumn: mapping.followersColumn.trimmingCharacters(in: .whitespacesAndNewlines),
            viewsColumn: mapping.viewsColumn.trimmingCharacters(in: .whitespacesAndNewlines),
            likesColumn: mapping.likesColumn.trimmingCharacters(in: .whitespacesAndNewlines),
            worksColumn: mapping.worksColumn.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard !clean.name.isEmpty else { return .failure(.message("映射模板名称不能为空")) }
        guard !clean.platform.isEmpty else { return .failure(.message("映射模板平台不能为空")) }
        guard !clean.dateColumn.isEmpty else { return .failure(.message("日期列名不能为空")) }
        guard !clean.followersColumn.isEmpty else { return .failure(.message("粉丝数列名不能为空")) }

        var rows = rawState["accountCsvMappings"] as? [[String: Any]] ?? []
        if let idx = rows.firstIndex(where: {
            ($0["name"] as? String) == clean.name && ($0["platform"] as? String) == clean.platform
        }) {
            rows[idx] = clean.toDict()
        } else {
            rows.append(clean.toDict())
        }
        rawState["accountCsvMappings"] = rows

        do {
            try persist(reason: "save_account_csv_mapping")
            rebuildItems()
            statusMessage = "已保存 \(clean.platform) 列映射「\(clean.name)」"
            errorMessage = nil
            notify()
            return .success(clean)
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "保存列映射失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }

    static func parseAccountCSV(_ rawText: String) -> (headers: [String], rows: [(lineNumber: Int, fields: [String])]) {
        var text = rawText
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let delimiter: Character = (!firstLine.contains(",") && firstLine.contains("\t")) ? "\t" : ","

        var parsedRecords: [(lineNumber: Int, fields: [String])] = []
        var currentFields: [String] = []
        var currentCell = ""
        var inQuotes = false
        var lineNum = 1
        var recordStartLine = 1

        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentCell.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    if ch == "\n" { lineNum += 1 }
                    currentCell.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == delimiter {
                    currentFields.append(currentCell.trimmingCharacters(in: .whitespacesAndNewlines))
                    currentCell = ""
                } else if ch == "\n" {
                    currentFields.append(currentCell.trimmingCharacters(in: .whitespacesAndNewlines))
                    let hasNonEmpty = currentFields.contains { !$0.isEmpty }
                    if hasNonEmpty {
                        parsedRecords.append((recordStartLine, currentFields))
                    }
                    currentFields = []
                    currentCell = ""
                    lineNum += 1
                    recordStartLine = lineNum
                } else {
                    currentCell.append(ch)
                }
            }
            i += 1
        }
        if !currentCell.isEmpty || !currentFields.isEmpty {
            currentFields.append(currentCell.trimmingCharacters(in: .whitespacesAndNewlines))
            if currentFields.contains(where: { !$0.isEmpty }) {
                parsedRecords.append((recordStartLine, currentFields))
            }
        }

        guard let headerRecord = parsedRecords.first else {
            return ([], [])
        }
        let headers = headerRecord.fields.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return (headers, Array(parsedRecords.dropFirst()))
    }

    func previewAccountCSVImport(
        csvText: String,
        accountId: String,
        mapping: AccountCSVColumnMapping,
        fileName: String
    ) -> Result<AccountCSVImportPreview, AccountInputError> {
        guard let account = account(byID: accountId) else {
            return .failure(.message("找不到目标账号：\(accountId)"))
        }
        let parsed = Self.parseAccountCSV(csvText)
        guard !parsed.headers.isEmpty else {
            return .failure(.message("CSV 文件为空或缺少表头行"))
        }

        func columnIndex(_ name: String) -> Int? {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            return parsed.headers.firstIndex { $0 == clean }
        }

        guard let dateIdx = columnIndex(mapping.dateColumn) else {
            return .failure(.message("找不到日期列「\(mapping.dateColumn)」，当前表头：\(parsed.headers.joined(separator: ", "))"))
        }
        guard let followersIdx = columnIndex(mapping.followersColumn) else {
            return .failure(.message("找不到粉丝数列「\(mapping.followersColumn)」，当前表头：\(parsed.headers.joined(separator: ", "))"))
        }
        let viewsIdx = mapping.viewsColumn.isEmpty ? nil : columnIndex(mapping.viewsColumn)
        let likesIdx = mapping.likesColumn.isEmpty ? nil : columnIndex(mapping.likesColumn)
        let worksIdx = mapping.worksColumn.isEmpty ? nil : columnIndex(mapping.worksColumn)

        var activeByDate: [String: Int] = [:]
        for snap in accountSnapshots where snap.accountId == account.id && snap.status == AccountSnapshotStatus.active.rawValue {
            activeByDate[snap.date] = snap.followers
        }

        var willInsert: [AccountCSVPreviewRow] = []
        var willOverwrite: [AccountCSVPreviewRow] = []
        var invalidRows: [AccountCSVInvalidRow] = []

        func fieldAt(_ fields: [String], _ idx: Int?) -> String {
            guard let idx, idx >= 0, idx < fields.count else { return "" }
            return fields[idx].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        for row in parsed.rows {
            let summary = row.fields.joined(separator: " | ")
            let rawDate = fieldAt(row.fields, dateIdx)
            let normalizedDate: String
            switch ChineseNumberParser.normalizeDate(rawDate) {
            case .success(let value): normalizedDate = value
            case .failure(let err):
                invalidRows.append(AccountCSVInvalidRow(lineNumber: row.lineNumber, reason: err.localizedDescription, rawSummary: summary))
                continue
            }

            let rawFollowers = fieldAt(row.fields, followersIdx)
            let followers: Int
            switch ChineseNumberParser.parseInt(rawFollowers, fieldName: "粉丝数") {
            case .success(let value): followers = value
            case .failure(let err):
                invalidRows.append(AccountCSVInvalidRow(lineNumber: row.lineNumber, reason: err.localizedDescription, rawSummary: summary))
                continue
            }

            let views: Int?
            switch ChineseNumberParser.parseOptionalInt(fieldAt(row.fields, viewsIdx), fieldName: "累计播放/阅读") {
            case .success(let value): views = value
            case .failure(let err):
                invalidRows.append(AccountCSVInvalidRow(lineNumber: row.lineNumber, reason: err.localizedDescription, rawSummary: summary))
                continue
            }

            let likes: Int?
            switch ChineseNumberParser.parseOptionalInt(fieldAt(row.fields, likesIdx), fieldName: "累计获赞") {
            case .success(let value): likes = value
            case .failure(let err):
                invalidRows.append(AccountCSVInvalidRow(lineNumber: row.lineNumber, reason: err.localizedDescription, rawSummary: summary))
                continue
            }

            let works: Int?
            switch ChineseNumberParser.parseOptionalInt(fieldAt(row.fields, worksIdx), fieldName: "作品数") {
            case .success(let value): works = value
            case .failure(let err):
                invalidRows.append(AccountCSVInvalidRow(lineNumber: row.lineNumber, reason: err.localizedDescription, rawSummary: summary))
                continue
            }

            if let existingFollowers = activeByDate[normalizedDate] {
                willOverwrite.append(AccountCSVPreviewRow(
                    lineNumber: row.lineNumber,
                    accountId: account.id,
                    date: normalizedDate,
                    followers: followers,
                    views: views,
                    likes: likes,
                    works: works,
                    existingFollowers: existingFollowers
                ))
            } else {
                willInsert.append(AccountCSVPreviewRow(
                    lineNumber: row.lineNumber,
                    accountId: account.id,
                    date: normalizedDate,
                    followers: followers,
                    views: views,
                    likes: likes,
                    works: works,
                    existingFollowers: nil
                ))
            }
            activeByDate[normalizedDate] = followers
        }

        return .success(AccountCSVImportPreview(
            accountId: account.id,
            platform: account.platform,
            fileName: fileName,
            headers: parsed.headers,
            willInsert: willInsert,
            willOverwrite: willOverwrite,
            invalidRows: invalidRows
        ))
    }

    @discardableResult
    func commitAccountCSVImport(
        _ preview: AccountCSVImportPreview,
        sourceOverride: String? = nil,
        statusOverride: String? = nil
    ) -> Result<Int, AccountInputError> {
        guard account(byID: preview.accountId) != nil else {
            return .failure(.message("目标账号不存在：\(preview.accountId)"))
        }
        let orderedRows = preview.validRowsOrdered
        guard !orderedRows.isEmpty else {
            return .failure(.message("没有可写入的有效 CSV 数据行"))
        }

        let source = sourceOverride ?? "csv:\(preview.platform):\(preview.fileName)"
        let targetStatus: AccountSnapshotStatus
        if let statusOverride, let explicit = AccountSnapshotStatus(rawValue: statusOverride) {
            targetStatus = explicit
        } else if source.hasPrefix("agent:") {
            targetStatus = .pending
        } else {
            targetStatus = .active
        }

        let nowISO = ISO8601DateFormatter().string(from: Date())
        var rows = rawState["accountSnapshots"] as? [[String: Any]] ?? []
        for item in orderedRows {
            let record = AccountSnapshotRecord(
                id: "acctsnap_" + UUID().uuidString.lowercased(),
                accountId: preview.accountId,
                date: item.date,
                followers: item.followers,
                views: item.views,
                likes: item.likes,
                works: item.works,
                source: source,
                capturedAt: nowISO,
                status: targetStatus.rawValue,
                submittedBy: source.hasPrefix("agent:") ? source : "",
                submittedAt: source.hasPrefix("agent:") ? nowISO : "",
                decidedAt: targetStatus == .active && !source.hasPrefix("agent:") ? nowISO : "",
                previousValuesNote: ""
            )
            if targetStatus == .active {
                _ = upsertActiveSnapshot(record, into: &rows)
            } else {
                rows.append(record.toDict())
            }
        }
        rawState["accountSnapshots"] = rows

        do {
            try persist(reason: "import_account_csv")
            rebuildItems()
            statusMessage = targetStatus == .pending
                ? "已投递 \(orderedRows.count) 条待确认 CSV 快照（\(source)）"
                : "已导入 \(orderedRows.count) 条账号 CSV 快照（新增 \(preview.willInsert.count)，覆盖 \(preview.willOverwrite.count)）"
            errorMessage = nil
            notify()
            return .success(orderedRows.count)
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "写入账号 CSV 快照失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }
}
