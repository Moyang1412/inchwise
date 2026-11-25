import Foundation

enum AccountInputError: LocalizedError, Error, Equatable {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text):
            return text
        }
    }
}

enum AccountSnapshotStatus: String, CaseIterable {
    case active
    case pending
    case rejected

    var displayTitle: String {
        switch self {
        case .active: return "已生效"
        case .pending: return "待确认"
        case .rejected: return "已拒绝"
        }
    }
}

struct AccountRecord: Equatable {
    var id: String
    var brand: String
    var platform: String
    var displayName: String
    var url: String
    var enabled: Bool
    var notes: String

    static let supportedPlatforms = ["B站", "小红书", "抖音", "视频号", "YouTube", "X", "Instagram", "TikTok"]

    static let presetAccounts: [AccountRecord] = [
        AccountRecord(id: "acct_modian_bilibili", brand: "墨点实验室", platform: "B站", displayName: "墨点实验室", url: "", enabled: true, notes: ""),
        AccountRecord(id: "acct_modian_youtube", brand: "墨点实验室", platform: "YouTube", displayName: "墨点实验室", url: "", enabled: true, notes: ""),
        AccountRecord(id: "acct_modian_douyin", brand: "墨点实验室", platform: "抖音", displayName: "墨点实验室", url: "", enabled: true, notes: ""),
        AccountRecord(id: "acct_modian_xiaohongshu", brand: "墨点实验室", platform: "小红书", displayName: "墨点实验室", url: "", enabled: true, notes: ""),
        AccountRecord(id: "acct_moyang_bilibili", brand: "莫扬", platform: "B站", displayName: "莫扬", url: "", enabled: true, notes: "我的世界频道"),
        AccountRecord(id: "acct_moyang_youtube", brand: "莫扬", platform: "YouTube", displayName: "莫扬", url: "", enabled: true, notes: "我的世界频道"),
        AccountRecord(id: "acct_moyang_douyin", brand: "莫扬", platform: "抖音", displayName: "莫扬", url: "", enabled: true, notes: "我的世界频道"),
        AccountRecord(id: "acct_moyang_xiaohongshu", brand: "莫扬", platform: "小红书", displayName: "莫扬", url: "", enabled: true, notes: "我的世界频道"),
    ]

    static let extendedPresetAccounts: [AccountRecord] = [
        AccountRecord(id: "acct_modian_channels", brand: "墨点实验室", platform: "视频号", displayName: "墨点实验室", url: "", enabled: true, notes: ""),
        AccountRecord(id: "acct_modian_x", brand: "墨点实验室", platform: "X", displayName: "墨点实验室", url: "", enabled: true, notes: ""),
        AccountRecord(id: "acct_modian_instagram", brand: "墨点实验室", platform: "Instagram", displayName: "墨点实验室", url: "", enabled: true, notes: ""),
        AccountRecord(id: "acct_moyang_channels", brand: "莫扬", platform: "视频号", displayName: "莫扬", url: "", enabled: true, notes: "我的世界频道"),
        AccountRecord(id: "acct_moyang_x", brand: "莫扬", platform: "X", displayName: "莫扬", url: "", enabled: true, notes: "我的世界频道"),
        AccountRecord(id: "acct_moyang_instagram", brand: "莫扬", platform: "Instagram", displayName: "莫扬", url: "", enabled: true, notes: "我的世界频道"),
    ]

    init(id: String, brand: String, platform: String, displayName: String, url: String = "", enabled: Bool = true, notes: String = "") {
        self.id = id
        self.brand = brand
        self.platform = platform
        self.displayName = displayName
        self.url = url
        self.enabled = enabled
        self.notes = notes
    }

    init(dict: [String: Any]) {
        let fallbackID = (dict["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? ("acct_" + UUID().uuidString.lowercased())
        self.id = fallbackID
        let rawPlatform = (dict["platform"] as? String ?? "B站").trimmingCharacters(in: .whitespacesAndNewlines)
        self.platform = rawPlatform.isEmpty ? "B站" : rawPlatform
        let rawDisplay = (dict["displayName"] as? String)
            ?? (dict["handle"] as? String)
            ?? (dict["name"] as? String)
            ?? fallbackID
        self.displayName = rawDisplay.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBrand = (dict["brand"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rawBrand, !rawBrand.isEmpty {
            self.brand = rawBrand
        } else {
            self.brand = self.displayName.isEmpty ? "未分组" : self.displayName
        }
        self.url = (dict["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let flag = dict["enabled"] as? Bool {
            self.enabled = flag
        } else if let status = dict["status"] as? String {
            self.enabled = status != "disabled"
        } else {
            self.enabled = true
        }
        self.notes = (dict["notes"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func toDict(preserving existing: [String: Any]? = nil) -> [String: Any] {
        var dict = existing ?? [:]
        dict["id"] = id
        dict["brand"] = brand
        dict["platform"] = platform
        dict["displayName"] = displayName
        dict["handle"] = displayName
        dict["url"] = url.isEmpty ? NSNull() : url
        dict["enabled"] = enabled
        dict["status"] = enabled ? "active" : "disabled"
        dict["notes"] = notes
        if dict["ownerScope"] == nil { dict["ownerScope"] = "self" }
        if dict["sourceKind"] == nil {
            dict["sourceKind"] = (AccountRecord.presetAccounts + AccountRecord.extendedPresetAccounts).contains(where: { $0.id == id }) ? "preset" : "manual"
        }
        if dict["sourceRef"] == nil { dict["sourceRef"] = "native:account:\(id)" }
        return dict
    }

    func matchesQuery(_ query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if needle.isEmpty { return true }
        return id.lowercased().contains(needle)
            || brand.lowercased().contains(needle)
            || platform.lowercased().contains(needle)
            || displayName.lowercased().contains(needle)
            || notes.lowercased().contains(needle)
    }
}

/// The largest count (followers, plays, likes…) the app keeps. No account or video comes near a trillion; a value
/// past it is a typo or a broken file. Holding every count to it is what keeps totals safe: `Int` addition traps on
/// overflow, and three accounts at 4×10¹⁸ — each under the old per-value limit — crashed 账号's brand summary.
enum MetricCeiling {
    static let value = 1_000_000_000_000

    static func clamp(_ count: Int) -> Int { min(max(0, count), value) }
    static func clamp(_ count: Int?) -> Int? { count.map { clamp($0) } }
    /// From JSON: NSNumber may hold a Double or an out-of-range value; `intValue` on those is not a count.
    static func clamp(_ number: NSNumber?) -> Int? {
        guard let number else { return nil }
        let double = number.doubleValue
        guard double.isFinite else { return double > 0 ? value : 0 }
        return double >= Double(value) ? value : clamp(number.intValue)
    }
}

struct AccountSnapshotRecord: Equatable {
    var id: String
    var accountId: String
    var date: String
    var followers: Int
    var views: Int?
    var likes: Int?
    var works: Int?
    var source: String
    var capturedAt: String
    var status: String
    var submittedBy: String
    var submittedAt: String
    var decidedAt: String
    var previousValuesNote: String

    var statusEnum: AccountSnapshotStatus {
        AccountSnapshotStatus(rawValue: status) ?? .active
    }

    init(
        id: String,
        accountId: String,
        date: String,
        followers: Int,
        views: Int? = nil,
        likes: Int? = nil,
        works: Int? = nil,
        source: String,
        capturedAt: String,
        status: String = AccountSnapshotStatus.active.rawValue,
        submittedBy: String = "",
        submittedAt: String = "",
        decidedAt: String = "",
        previousValuesNote: String = ""
    ) {
        self.id = id
        self.accountId = accountId
        self.date = date
        self.followers = MetricCeiling.clamp(followers)
        self.views = MetricCeiling.clamp(views)
        self.likes = MetricCeiling.clamp(likes)
        self.works = MetricCeiling.clamp(works)
        self.source = source
        self.capturedAt = capturedAt
        self.status = status
        self.submittedBy = submittedBy
        self.submittedAt = submittedAt
        self.decidedAt = decidedAt
        self.previousValuesNote = previousValuesNote
    }

    init?(dict: [String: Any]) {
        guard let accountId = dict["accountId"] as? String, !accountId.isEmpty,
              let date = dict["date"] as? String, !date.isEmpty else {
            return nil
        }
        let parsedFollowers = MetricCeiling.clamp(dict["followers"] as? NSNumber) ?? 0
        self.id = (dict["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? ("acctsnap_" + UUID().uuidString.lowercased())
        self.accountId = accountId
        self.date = date
        self.followers = parsedFollowers
        self.views = MetricCeiling.clamp(dict["views"] as? NSNumber)
        self.likes = MetricCeiling.clamp(dict["likes"] as? NSNumber)
        self.works = MetricCeiling.clamp(dict["works"] as? NSNumber)
        self.source = dict["source"] as? String ?? "manual"
        self.capturedAt = dict["capturedAt"] as? String ?? ""
        let rawStatus = dict["status"] as? String ?? AccountSnapshotStatus.active.rawValue
        self.status = AccountSnapshotStatus(rawValue: rawStatus)?.rawValue ?? AccountSnapshotStatus.active.rawValue
        self.submittedBy = dict["submittedBy"] as? String ?? ""
        self.submittedAt = dict["submittedAt"] as? String ?? ""
        self.decidedAt = dict["decidedAt"] as? String ?? ""
        self.previousValuesNote = dict["previousValuesNote"] as? String ?? ""
    }

    func toDict() -> [String: Any] {
        [
            "id": id,
            "accountId": accountId,
            "date": date,
            "followers": followers,
            "views": views.map { $0 as Any } ?? NSNull(),
            "likes": likes.map { $0 as Any } ?? NSNull(),
            "works": works.map { $0 as Any } ?? NSNull(),
            "source": source,
            "capturedAt": capturedAt,
            "status": status,
            "submittedBy": submittedBy,
            "submittedAt": submittedAt,
            "decidedAt": decidedAt,
            "previousValuesNote": previousValuesNote,
        ]
    }

    func auditNoteEntry() -> String {
        var parts = ["粉丝=\(followers)"]
        if let views { parts.append("播放=\(views)") }
        if let likes { parts.append("获赞=\(likes)") }
        if let works { parts.append("作品=\(works)") }
        parts.append("来源=\(source)")
        let timeLabel = capturedAt.isEmpty ? "未知时间" : capturedAt
        return "覆盖前(\(timeLabel)): \(parts.joined(separator: ", "))"
    }
}

enum ChineseNumberParser {
    static func parseInt(_ raw: String, fieldName: String = "数值") -> Result<Int, AccountInputError> {
        let trimmed = raw
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.message("\(fieldName)不能为空"))
        }
        if trimmed.hasPrefix("-") {
            return .failure(.message("\(fieldName)不能为负数：「\(trimmed)」"))
        }

        var normalized = trimmed
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "，", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("+") {
            normalized.removeFirst()
            normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !normalized.isEmpty else {
            return .failure(.message("\(fieldName)格式无效：「\(trimmed)」"))
        }

        var multiplier = 1
        var hasUnit = false
        if normalized.hasSuffix("万") || normalized.hasSuffix("w") || normalized.hasSuffix("W") {
            multiplier = 10_000
            hasUnit = true
            normalized.removeLast()
        } else if normalized.hasSuffix("千") || normalized.hasSuffix("k") || normalized.hasSuffix("K") {
            multiplier = 1_000
            hasUnit = true
            normalized.removeLast()
        }
        normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)

        let bodyRange = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        guard let regex = try? NSRegularExpression(pattern: "^(?:\\d+(?:\\.\\d+)?|\\.\\d+)$"),
              regex.firstMatch(in: normalized, options: [], range: bodyRange) != nil else {
            return .failure(.message("\(fieldName)格式无效「\(trimmed)」，请填写整数或如 1.2万 / 12,345 / 1.2w"))
        }

        if !hasUnit && normalized.contains(".") {
            return .failure(.message("\(fieldName)需要整数或带「万/w」单位：「\(trimmed)」"))
        }

        guard let base = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else {
            return .failure(.message("\(fieldName)无法解析为数字：「\(trimmed)」"))
        }
        var product = base * Decimal(multiplier)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &product, 0, .plain)

        let maxAllowed = Decimal(MetricCeiling.value)
        if rounded > maxAllowed {
            return .failure(.message("\(fieldName)超出有效整数范围：「\(trimmed)」"))
        }
        let resultValue = NSDecimalNumber(decimal: rounded).intValue
        guard resultValue >= 0 else {
            return .failure(.message("\(fieldName)不能为负数：「\(trimmed)」"))
        }
        return .success(resultValue)
    }

    static func parseOptionalInt(_ raw: String, fieldName: String = "数值") -> Result<Int?, AccountInputError> {
        let trimmed = raw
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .success(nil)
        }
        switch parseInt(trimmed, fieldName: fieldName) {
        case .success(let value):
            return .success(value)
        case .failure(let err):
            return .failure(err)
        }
    }

    static func parseJSONInt(_ value: Any?, fieldName: String, required: Bool) -> Result<Int?, AccountInputError> {
        guard let value, !(value is NSNull) else {
            return required
                ? .failure(.message("\(fieldName)不能为空"))
                : .success(nil)
        }
        if let str = value as? String {
            return required
                ? parseInt(str, fieldName: fieldName).map { Optional($0) }
                : parseOptionalInt(str, fieldName: fieldName)
        }
        if let number = value as? NSNumber {
            if String(cString: number.objCType) == "c" {
                return .failure(.message("\(fieldName)不能为布尔值"))
            }
            let rawDouble = number.doubleValue
            if rawDouble < 0 || !rawDouble.isFinite || floor(rawDouble) != rawDouble {
                return .failure(.message("\(fieldName)必须为非负整数"))
            }
            if rawDouble > Double(MetricCeiling.value) {
                return .failure(.message("\(fieldName)超出有效整数范围：\(number)"))
            }
            return .success(number.intValue)
        }
        return .failure(.message("\(fieldName)类型无效"))
    }

    static func normalizeDate(_ raw: String) -> Result<String, AccountInputError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.message("日期不能为空，请使用 YYYY-MM-DD 格式"))
        }
        var datePart = trimmed
        if let tIndex = trimmed.firstIndex(of: "T") {
            datePart = String(trimmed[..<tIndex])
        } else if let spaceIndex = trimmed.firstIndex(of: " ") {
            datePart = String(trimmed[..<spaceIndex])
        }
        datePart = datePart.replacingOccurrences(of: "/", with: "-")
        let pieces = datePart.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3,
              pieces[0].count == 4,
              let year = Int(pieces[0]),
              let month = Int(pieces[1]),
              let day = Int(pieces[2]),
              year >= 2000 && year <= 2100 else {
            return .failure(.message("日期格式无效「\(trimmed)」，需要 YYYY-MM-DD"))
        }
        let candidate = String(format: "%04d-%02d-%02d", year, month, day)
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.isLenient = false
        formatter.dateFormat = "yyyy-MM-dd"
        guard formatter.date(from: candidate) != nil else {
            return .failure(.message("日期不存在「\(trimmed)」，请检查月份或天数"))
        }
        return .success(candidate)
    }

    static func format(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        formatter.usesGroupingSeparator = true
        formatter.groupingSize = 3
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
