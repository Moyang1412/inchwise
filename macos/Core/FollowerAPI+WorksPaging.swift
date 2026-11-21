import Foundation

/// A works list comes a page at a time (B站 50, 小红书 and 抖音 about 20, YouTube one page). An account's first works
/// fetch follows the pages to the end so its whole history shows; later refreshes ask for the newest page only.
/// Each page is one TikHub request (one budget slot).
extension FollowerAPI {
    struct WorksPages {
        let works: [FollowerWork]
        /// The first page, for diagnostics and the author's photo.
        let first: Row
        let pages: Int
        /// The history is fetched: the last page, a page with nothing new, a refused cursor, or enough to keep.
        let complete: Bool
        /// Where an unfinished history stopped (the cursor of the next page), for the next refresh to resume.
        let resumeAt: [String: String]?
        /// Why it stopped early, when that's worth telling (budget used up, a timeout, a failed page).
        let stopped: String?
    }

    /// At most this many pages per account in one fetch; it also stops once it holds as many works as are kept.
    static let worksPageLimit = 30

    /// `allPages`: follow every page (an account's first fetch), starting again at `resume` after the newest page
    /// when an earlier fetch stopped partway. Otherwise it reads on only while every work on a page is new to
    /// `known` — more posts went up since the last refresh than one page holds.
    static func worksPages(_ operation: Operation = .works, platform: String, value: String, key: String, allPages: Bool, known: Set<String> = [],
                           resume: [String: String]? = nil, keep: Int = 500, now: Date = Date(),
                           transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> WorksPages {
        let first = try await request(operation, platform: platform, value: value, key: key, transport: transport)
        var works = workStats(first, platform: platform, now: now)
        var seen = Set(works.map(\.id))
        var pages = 1
        func readOn(_ page: [FollowerWork]) -> Bool { allPages || (!page.isEmpty && !page.contains { known.contains($0.id) }) }
        var next = readOn(works) ? nextWorksPage(first, platform: platform) : nil
        if allPages, next != nil, let resume { next = resume }
        var complete = next == nil
        while let cursor = next {
            guard pages < worksPageLimit, works.count < keep else { complete = true; break }
            let row: Row
            do {
                row = try await request(operation, platform: platform, value: value, key: key, page: cursor, transport: transport)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                // Keep the pages that came in. A cursor the platform rejects outright (400, 404, 422) will be
                // rejected next time too, so the history counts as fetched; anything else (budget, payment, auth,
                // timeouts, rate limits, outages) resumes here next time.
                if case IntegrationError.http(_, let status) = error, [400, 404, 422].contains(status) {
                    return WorksPages(works: works, first: first, pages: pages, complete: true, resumeAt: nil, stopped: nil)
                }
                return WorksPages(works: works, first: first, pages: pages, complete: false, resumeAt: cursor,
                                  stopped: error.localizedDescription)
            }
            pages += 1
            let fresh = workStats(row, platform: platform, now: now).filter { seen.insert($0.id).inserted }
            // A page with nothing new (the cursor was ignored and an earlier page came back) ends it.
            guard !fresh.isEmpty else { complete = true; break }
            works += fresh
            next = readOn(fresh) ? nextWorksPage(row, platform: platform) : nil
            complete = next == nil
        }
        return WorksPages(works: works, first: first, pages: pages, complete: complete, resumeAt: nil, stopped: nil)
    }

    /// What to send for the page after `row`, or nil when it was the last one.
    static func nextWorksPage(_ row: Row, platform: String) -> [String: String]? {
        let all = rows(row)
        switch platform {
        case "B站":
            // data.page: { pn, ps, count }
            guard let info = all.first(where: { $0["pn"] != nil && $0["ps"] != nil && $0["count"] != nil }),
                  let pn = pageNumber(info["pn"]), let ps = pageNumber(info["ps"]), let count = pageNumber(info["count"]),
                  ps > 0, pn * ps < count else { return nil }
            return ["pn": String(pn + 1)]
        case "抖音":
            // { aweme_list, has_more, max_cursor }
            guard let holder = all.first(where: { $0["max_cursor"] != nil }), truthy(holder["has_more"]),
                  let cursor = text(holder, ["max_cursor"]), cursor != "0" else { return nil }
            return ["max_cursor": cursor]
        case "小红书":
            // { has_more, notes: [{ …, cursor }] }: the next page starts after the last note's cursor.
            guard let holder = all.first(where: { $0["notes"] is [Row] }), truthy(holder["has_more"]),
                  let last = (holder["notes"] as? [Row])?.last, let cursor = text(last, ["cursor"]) else { return nil }
            return ["cursor": cursor]
        case "YouTube":
            let keys = ["continuation_token", "continuationToken", "continuation", "next_token", "nextToken", "next_page_token"]
            guard let token = all.lazy.compactMap({ text($0, keys) }).first else { return nil }
            return ["continuation_token": token]
        default:
            return nil
        }
    }

    private static func pageNumber(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return (value as? String).flatMap { Int($0) }
    }

    private static func truthy(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.intValue != 0 }
        if let text = value as? String { return ["1", "true", "yes"].contains(text.lowercased()) }
        return false
    }
}
