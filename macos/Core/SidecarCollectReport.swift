import Foundation

/// What `hub collect` actually did, in words: how many days of followers took effect (and so reached 今天), how many
/// wait in 待审 because they differ from a number typed in, and for each platform that added nothing, why.
enum SidecarCollectReport {
    static let platformNames = ["bilibili": "B站", "xhs": "小红书", "douyin": "抖音", "channels": "视频号",
                                "youtube": "YouTube", "x": "X", "instagram": "Instagram"]

    /// nil when the output isn't the collect JSON (an older sidecar, or something printed before it).
    static func summary(from output: String) -> String? {
        guard let start = output.range(of: "{")?.lowerBound,
              let data = String(output[start...]).data(using: .utf8),
              let byBrand = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var updated = 0, waiting = 0, kept = 0, proposals = 0
        var problems: [String] = []
        for key in byBrand.keys.sorted() {
            guard let result = byBrand[key] as? [String: Any] else { continue }
            let brand = result["accountBrand"] as? String ?? result["brand"] as? String ?? key
            if result["noAccounts"] as? Bool == true {
                problems.append("\(brand)：积微里还没有这个品牌的平台账号，没有打开浏览器")
                continue
            }
            if let skipped = result["skipped"] as? String {
                problems.append("\(brand)：\(skipped)")
                continue
            }
            let followers = result["followers"] as? [String: Any] ?? [:]
            for slug in followers.keys.sorted() {
                let name = platformNames[slug] ?? slug
                guard let item = followers[slug] as? [String: Any] else { continue }
                if let days = item["queued"] as? [[String: Any]] {
                    let statuses = days.map { $0["status"] as? String ?? "pending" }
                    updated += statuses.filter { $0 == "active" }.count
                    waiting += statuses.filter { $0 == "pending" }.count
                    kept += statuses.filter { $0 == "kept" }.count
                    if days.isEmpty { problems.append("\(brand) · \(name)：读到了，但没有新的日期") }
                    if let history = item["historyError"] as? String {
                        problems.append("\(brand) · \(name)：今天的数读到了，历史曲线没取到（\(history.prefix(60))）")
                    }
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
        var lines: [String] = []
        if updated > 0 { lines.append("采集完成：\(updated) 天的粉丝数已更新，「今天」和曲线已同步。") }
        if waiting > 0 { lines.append("\(waiting) 天和你手填的数不同，放进了待审，请在本页上方决定用哪个。") }
        if proposals > 0 { lines.append("\(proposals) 份作品数据进了待审，请在本页上方核对采纳。") }
        if lines.isEmpty { lines.append(kept > 0 ? "采集完成，粉丝数和已有的一样，没有要改的。" : "采集完成，但没有读到新数据。") }
        lines += problems.prefix(8)
        if problems.count > 8 { lines.append("另有 \(problems.count - 8) 个平台没有写入") }
        return lines.joined(separator: "\n")
    }
}
