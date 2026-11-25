import Foundation

struct TikHubDiagnostics: Equatable, Sendable {
    let balance: Double?
    let freeCredit: Double?
    let keyName: String?
    let summary: String
}

extension FollowerAPI {
    /// Strictly read-only monthly quota reader. Returns `(0, monthlyRequestLimit)` when `<budgetRoot>/<YYYY-MM>.json`
    /// or `<budgetRoot>` does not exist yet without creating any files or `budget.lock`. Fails closed on conflicts,
    /// corrupt JSON, or negative counts.
    static func monthlyUsage(
        support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
        date: Date = Date()
    ) throws -> (used: Int, limit: Int) {
        let root = try budgetRootForRequest(support: support)
        let file = root.appendingPathComponent(String(day(date).prefix(7)) + ".json")
        guard FileManager.default.fileExists(atPath: file.path) else {
            return (0, monthlyRequestLimit)
        }
        let data = try Data(contentsOf: file)
        let used = try JSONDecoder().decode(Int.self, from: data)
        guard used >= 0 else {
            throw IntegrationError.message("本月额度记录格式无效。")
        }
        return (used, monthlyRequestLimit)
    }

    static func testTikHubConnection(
        key: String,
        transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production
    ) async throws -> TikHubDiagnostics {
        guard let cleanKey = IntegrationCredentials.normalizedKey(key) else {
            throw IntegrationError.missingKey(.tikHub)
        }
        let http = IntegrationHTTP(provider: .tikHub, key: cleanKey, transport: transport)
        let (data, _) = try await http.request(
            "/api/v1/tikhub/user/get_user_info",
            method: "GET",
            timeout: IntegrationLimits.followerRequest
        )
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? Row else {
            throw IntegrationError.malformed(.tikHub)
        }
        guard let code = nonBoolInt(envelope["code"]) else {
            throw IntegrationError.malformed(.tikHub)
        }
        guard code == 200 else {
            if (400...599).contains(code) {
                throw IntegrationError.http(.tikHub, code)
            }
            throw IntegrationError.toolFailure(.tikHub)
        }
        let inner = (envelope["data"] as? Row) ?? envelope
        let userData = (inner["user_data"] as? Row) ?? (envelope["user_data"] as? Row)
        let keyData = (inner["api_key_data"] as? Row) ?? (envelope["api_key_data"] as? Row)
        guard userData != nil || keyData != nil else {
            throw IntegrationError.malformed(.tikHub)
        }
        if userData?["account_disabled"] as? Bool == true {
            throw IntegrationError.message("TikHub 账户已被停用。")
        }

        func doubleValue(_ value: Any?) -> Double? {
            if let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
                return num.doubleValue
            }
            if let text = value as? String {
                return Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return nil
        }

        let balance = doubleValue(userData?["balance"])
        let freeCredit = doubleValue(userData?["free_credit"])
        let keyName = (keyData?["api_key_name"] as? String ?? keyData?["name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = (keyName?.isEmpty == false) ? keyName : nil

        let summary: String
        if let balance {
            summary = "连接正常 · 余额 $\(String(format: "%.2f", balance))"
        } else if let freeCredit {
            summary = "连接正常 · 赠送额度 $\(String(format: "%.2f", freeCredit))"
        } else {
            summary = "连接正常"
        }
        return TikHubDiagnostics(balance: balance, freeCredit: freeCredit, keyName: cleanName, summary: summary)
    }
}
