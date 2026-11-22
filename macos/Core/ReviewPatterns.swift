import Foundation

/// 复盘规律: across many videos, which kinds did better than their account's usual — when they went out, how long the
/// title was, what the notes said went wrong. Each video counts as its plays (赞 where plays are private) over the median
/// of its account's other videos, so a big account and a small one weigh the same. Only videos at least a week old
/// count (a newer one is still growing), and a group needs a few videos before it's shown at all.
struct ReviewPatterns: Equatable {
    struct Group: Equatable {
        let label: String
        let count: Int
        /// The median of the group's ratios: 1.3 = 30% above the account's usual.
        let median: Double
        /// The groups' video IDs, for 「看这几条」.
        let workIDs: [String]
    }

    struct Dimension: Equatable {
        let title: String
        let groups: [Group]
        /// The best group against the worst, when they're far enough apart to mention.
        var finding: String? {
            guard let best = groups.max(by: { $0.median < $1.median }), let worst = groups.min(by: { $0.median < $1.median }),
                  best != worst, best.median / max(worst.median, 0.0001) >= 1.25 else { return nil }
            return "「\(best.label)」的作品比「\(worst.label)」的高 \(Int(((best.median / max(worst.median, 0.0001)) - 1) * 100))%"
        }
    }

    let sampleCount: Int
    let dimensions: [Dimension]

    static let minimumAge: TimeInterval = 7 * 86_400
    static let minimumGroup = 3
    static let minimumSample = 8
    /// The 「哪里不足」 starters, the problems patterns are counted by.
    static let problemStarters = ["开头慢", "节奏拖", "信息太满", "画面单调", "标题不准", "结尾仓促"]

    /// One video's ratio to its account's usual, or nil (too young, no count, account too small to compare).
    static func ratio(_ work: PublishedWork, among all: [PublishedWork], now: Date) -> Double? {
        guard let published = work.publishedAt, now.timeIntervalSince(published) >= minimumAge,
              let own = work.reviewBasis.value, own > 0 else { return nil }
        let settled = all.filter { other in
            guard let date = other.publishedAt else { return false }
            return now.timeIntervalSince(date) >= minimumAge
        }
        guard let median = WorkComparison.make(for: work, among: settled).medianCount, median > 0 else { return nil }
        return Double(own) / median
    }

    static func make(works all: [PublishedWork], notes: [String: String], now: Date = Date(), calendar: Calendar = .current) -> ReviewPatterns {
        let rated = all.compactMap { work in ratio(work, among: all, now: now).map { (work, $0) } }
        guard rated.count >= minimumSample else { return ReviewPatterns(sampleCount: rated.count, dimensions: []) }

        func dimension(_ title: String, _ bucket: (PublishedWork) -> [String]) -> Dimension? {
            var groups: [String: [(String, Double)]] = [:]
            var order: [String] = []
            for (work, ratio) in rated {
                for label in bucket(work) {
                    if groups[label] == nil { order.append(label) }
                    groups[label, default: []].append((work.id, ratio))
                }
            }
            let shown = order.compactMap { label -> Group? in
                guard let members = groups[label], members.count >= minimumGroup,
                      let median = WorkComparison.median(members.map(\.1)) else { return nil }
                return Group(label: label, count: members.count, median: median, workIDs: members.map(\.0))
            }
            return shown.count >= 2 ? Dimension(title: title, groups: shown) : nil
        }

        let slots = ["上午 6–11 点", "中午 11–14 点", "下午 14–18 点", "晚上 18–22 点", "深夜 22–6 点"]
        let dimensions = [
            dimension("发布时间") { work in
                guard let date = work.publishedAt else { return [] }
                let hour = calendar.component(.hour, from: date)
                return [hour >= 6 && hour < 11 ? slots[0] : hour >= 11 && hour < 14 ? slots[1] : hour >= 14 && hour < 18 ? slots[2]
                        : hour >= 18 && hour < 22 ? slots[3] : slots[4]]
            },
            dimension("工作日还是周末") { work in
                guard let date = work.publishedAt else { return [] }
                return [calendar.isDateInWeekend(date) ? "周末" : "工作日"]
            },
            dimension("标题长短") { work in
                let length = work.title.count
                return [length <= 15 ? "15 字以内" : length <= 25 ? "16–25 字" : "25 字以上"]
            },
            dimension("标题带数字") { work in [work.title.contains(where: \.isNumber) ? "带数字" : "不带数字"] },
            dimension("标题是问句") { work in
                let asks = work.title.contains("？") || work.title.contains("?") || ["为什么", "怎么", "如何", "吗"].contains(where: work.title.contains)
                return [asks ? "问句" : "不是问句"]
            },
            dimension("复盘时写下的问题") { work in
                let note = notes[work.id] ?? ""
                let found = problemStarters.filter(note.contains)
                return found.isEmpty ? (note.isEmpty ? [] : ["没写这些问题"]) : found
            },
        ].compactMap { $0 }
        return ReviewPatterns(sampleCount: rated.count, dimensions: dimensions)
    }

    /// 「高 32%」「低 18%」「持平」 for a group's median ratio.
    static func versus(_ median: Double) -> (text: String, tone: Int) { WorkComparison.versus(median, 1) }
}

@MainActor
extension WorkspaceStore {
    /// Patterns over one brand's accounts, or every enabled account.
    func reviewPatterns(brand: String? = nil, now: Date = Date()) -> ReviewPatterns {
        let reviews = rawState["workReviews"] as? [String: [String: String]] ?? [:]
        let notes = reviews.mapValues { $0["shortcomings"] ?? "" }
        let works = allPublishedWorks().filter { brand == nil || $0.brand == brand }
        return ReviewPatterns.make(works: works, notes: notes, now: now)
    }
}
