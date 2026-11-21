import Foundation

/// What `hub collect` actually did, in words: how many days went into 待审, and for each platform that added nothing,
/// why. "采集完成，已进待审" used to show even when every page was logged out and nothing was queued.
enum SidecarCollectReport {
    static let platformNames = ["bilibili": "B站", "xhs": "小红书", "douyin": "抖音", "channels": "视频号",
                                "youtube": "YouTube", "x": "X", "instagram": "Instagram"]

    /// nil when the output isn't the collect JSON (an older sidecar, or something printed before it).
    static func summary(from output: String) -> String? {
        guard let start = output.range(of: "{")?.lowerBound,
              let data = String(output[start...]).data(using: .utf8),
              let byBrand = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var queued = 0, proposals = 0
        var problems: [String] = []
        for key in byBrand.keys.sorted() {
            guard let result = byBrand[key] as? [String: Any] else { continue }
            let brand = result["accountBrand"] as? String ?? result["brand"] as? String ?? key
            if result["noAccounts"] as? Bool == true {
                problems.append("\(brand)：积微里还没有这个品牌的平台账号，没有打开浏览器")
                continue
            }
            let followers = result["followers"] as? [String: Any] ?? [:]
            for slug in followers.keys.sorted() {
                let name = platformNames[slug] ?? slug
                guard let item = followers[slug] as? [String: Any] else { continue }
                if let days = item["queued"] as? [Any] {
                    queued += days.count
                    if days.isEmpty { problems.append("\(brand) · \(name)：读到了，但没有新的日期") }
                } else if let reason = item["skippedReason"] as? String {
                    problems.append("\(brand) · \(name)：" + (reason == "ambiguous_cutloom_account"
                        ? "积微里同平台有多个账号，分不清是哪个，没有写入"
                        : "积微里没有对应的账号，没有写入"))
                } else if let error = item["error"] as? String {
                    problems.append("\(brand) · \(name)：没取到（\(error.prefix(60))）")
                } else {
                    problems.append("\(brand) · \(name)：没取到，可能没登录")
                }
            }
            proposals += (result["metricProposals"] as? [Any])?.count ?? 0
        }
        var lines: [String]
        if queued == 0 && proposals == 0 {
            lines = ["采集完成，但没有新数据进待审。"]
        } else {
            var parts: [String] = []
            if queued > 0 { parts.append("\(queued) 天的粉丝数") }
            if proposals > 0 { parts.append("\(proposals) 份作品数据") }
            lines = ["采集完成：\(parts.joined(separator: "、"))进了待审，请在本页上方核对采纳。"]
        }
        lines += problems.prefix(8)
        if problems.count > 8 { lines.append("另有 \(problems.count - 8) 个平台没有写入") }
        return lines.joined(separator: "\n")
    }
}
