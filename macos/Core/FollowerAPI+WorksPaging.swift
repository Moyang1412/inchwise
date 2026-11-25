import Foundation

/// A works list comes a page at a time (B站 50, 小红书 and 抖音 about 20, YouTube one page); each page is one TikHub
/// request (one budget slot). Every refresh does two things, per list (an account's videos; YouTube's Shorts too):
///
/// 1. Catch up: read from the newest page until a page holds a work seen before. New posts, however many, are
///    taken in; the IDs count as seen only once that boundary is reached, so a catch-up cut short is redone.
/// 2. Fill in: while the history isn't complete, read older pages — from where the last fill-in stopped, or past
///    the boundary — until the list ends, a cursor stops moving, the page cap, or as many works as are kept.
///
/// What it has seen, where it stopped and whether it's complete live in `WorksListState`, apart from the works
/// kept for display, so trimming those never makes old pages look new.
extension FollowerAPI {
    struct WorksListState: Equatable {
        var binding: String
        /// IDs this list has returned, newest last (capped), whether or not they're still kept for display.
        var seen: [String] = []
        var complete = false
        /// The next older page to read when an earlier fill-in stopped partway.
        var resume: [String: String]?
        /// A list that failed or came back unreadable is left alone until then (one try a day, not every refresh).
        var retryAfter: Date?
        static let seenLimit = 3_000
    }

    struct WorksListFetch {
        let works: [FollowerWork]
        let state: WorksListState
        /// The first page read, for diagnostics and the author's photo.
        let first: Row
        let pages: Int
        /// Why it stopped early, when that's worth telling (budget used up, a timeout, a failed page).
        let stopped: String?
    }

    /// Pages per list in one refresh.
    static let worksPageLimit = 30

    /// Reads one list. Throws only when its newest page fails (nothing came in); later failures come back as `stopped`.
    static func fetchWorksList(_ operation: Operation = .works, platform: String, value: String, key: String,
                               state initial: WorksListState, keep: Int = 500, now: Date = Date(),
                               transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> WorksListFetch {
        var state = initial
        let seenBefore = Set(initial.seen)
        var works: [FollowerWork] = []
        var taken = Set<String>()
        var pages = 0
        var first: Row?
        func read(_ cursor: [String: String]?) async throws -> (row: Row, page: [FollowerWork]) {
            let row = try await request(operation, platform: platform, value: value, key: key, page: cursor ?? [:], transport: transport)
            pages += 1
            if first == nil { first = row }
            let page = workStats(row, platform: platform, now: now)
            works += page.filter { taken.insert($0.id).inserted }
            return (row, page)
        }
        func remember(_ ids: [String]) {
            var known = Set(state.seen)
            state.seen += ids.filter { known.insert($0).inserted }
            if state.seen.count > WorksListState.seenLimit { state.seen.removeFirst(state.seen.count - WorksListState.seenLimit) }
        }
        func finish(_ stopped: String? = nil) -> WorksListFetch {
            WorksListFetch(works: works, state: state, first: first ?? [:], pages: pages, stopped: stopped)
        }
        func refusedCursor(_ error: Error) -> Bool {
            if case IntegrationError.http(_, let status) = error { return [400, 404, 410, 422].contains(status) }
            return false
        }

        // 1. Catch up (a list read before): newest first, until a page holds something seen.
        var below: [String: String]?   // the page after the boundary
        if !seenBefore.isEmpty {
            var cursor: [String: String]?
            while true {
                let (row, page): (Row, [FollowerWork])
                do { (row, page) = try await read(cursor) }
                catch is CancellationError { throw CancellationError() }
                catch {
                    try Task.checkCancellation()
                    if pages == 0 { throw error }
                    return finish(error.localizedDescription)   // not remembered: the next refresh catches up again
                }
                let next = nextWorksPage(row, platform: platform)
                if page.contains(where: { seenBefore.contains($0.id) }) || next == nil || pages >= worksPageLimit {
                    if next == nil { state.complete = true; state.resume = nil }
                    below = next
                    break
                }
                cursor = next
            }
            remember(works.map(\.id))
        }
        guard !state.complete else { return finish() }

        // 2. Fill in older pages.
        var cursor: [String: String]? = seenBefore.isEmpty ? nil : (state.resume ?? below)
        var resuming = !seenBefore.isEmpty && state.resume != nil
        var previousPage: [String]?
        var budgetPages = worksPageLimit - (seenBefore.isEmpty ? 0 : pages)
        guard seenBefore.isEmpty || cursor != nil else { state.complete = true; state.resume = nil; return finish() }
        while budgetPages > 0 {
            budgetPages -= 1
            let (row, page): (Row, [FollowerWork])
            do { (row, page) = try await read(cursor) }
            catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                if cursor == nil, pages == 0 { throw error }   // the very first page of a new list
                if resuming, refusedCursor(error) {
                    // A saved cursor that no longer works (an expired token): drop it and fill in from the boundary.
                    resuming = false
                    state.resume = nil
                    guard let below, below != cursor else { state.complete = true; return finish() }
                    cursor = below
                    continue
                }
                if refusedCursor(error) { state.complete = true; state.resume = nil; return finish() }
                state.resume = cursor
                return finish(error.localizedDescription)
            }
            resuming = false
            let ids = page.map(\.id)
            remember(ids)
            if seenBefore.isEmpty, pages == 1, page.isEmpty {
                // The newest page of a list never read before came back with nothing readable: look again tomorrow.
                state.retryAfter = now.addingTimeInterval(86_400)
                return finish()
            }
            let next = nextWorksPage(row, platform: platform)
            // The end, a cursor that didn't move, or the same page again (the cursor was ignored).
            if next == nil || next == cursor || ids == previousPage || state.seen.count >= keep {
                state.complete = true
                state.resume = nil
                return finish()
            }
            previousPage = ids
            cursor = next
        }
        state.resume = cursor   // the page cap: carry on from here next refresh
        return finish()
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
        case "视频号":
            return wechatNextWorksPage(all)
        case "TikTok":
            return tiktokNextWorksPage(all)
        default:
            return nil
        }
    }

    private static func pageNumber(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return (value as? String).flatMap { Int($0) }
    }

    static func truthy(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.intValue != 0 }
        if let text = value as? String { return ["1", "true", "yes"].contains(text.lowercased()) }
        return false
    }
}
