import Foundation

struct FollowerReleaseMatches {
    private struct Candidate {
        let index: Int
        let accountID: String?
    }

    private struct URLSuffixes {
        let width: Int
        let mask: UInt64
        let idsBySuffix: [UInt64: [String]]
        let terminalBytes: [Bool]

        init(_ ids: Set<String>) {
            let width = min(8, ids.lazy.map { $0.utf8.count }.min() ?? 1)
            self.width = width
            mask = width == 8 ? .max : (1 << (width * 8)) - 1
            idsBySuffix = Dictionary(grouping: ids) { id in
                id.utf8.suffix(width).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            }
            var terminalBytes = Array(repeating: false, count: 256)
            for key in idsBySuffix.keys { terminalBytes[Int(key & 255)] = true }
            self.terminalBytes = terminalBytes
        }

        // Narrow possible identifiers by suffix before checking for the full substring.
        func insertMatches(in url: String, into matches: inout Set<String>) {
            var prefix = UInt64(0)
            for (offset, byte) in url.utf8.enumerated() {
                prefix = ((prefix << 8) | UInt64(byte)) & mask
                guard offset + 1 >= width, terminalBytes[Int(byte)], let ids = idsBySuffix[prefix] else { continue }
                for id in ids where !matches.contains(id) && url.contains(id) { matches.insert(id) }
            }
        }
    }

    private let byPlatform: [String: [String: [Candidate]]]

    init(releases: [[String: Any]], workIDsByPlatform: [String: Set<String>]) {
        guard !releases.isEmpty else { byPlatform = [:]; return }
        let wanted = workIDsByPlatform.mapValues { $0.filter { !$0.isEmpty } }
        let suffixes = wanted.mapValues(URLSuffixes.init)
        var matches: [String: [String: [Candidate]]] = [:]
        for (index, release) in releases.enumerated() {
            guard let platform = release["platform"] as? String, let ids = wanted[platform], !ids.isEmpty else { continue }
            var identifiers = Set<String>()
            for field in ["platformPostId", "externalId"] {
                if let id = release[field] as? String, ids.contains(id) { identifiers.insert(id) }
            }
            if let lookup = suffixes[platform] {
                for field in ["publishedUrl", "url"] {
                    if let url = release[field] as? String { lookup.insertMatches(in: url, into: &identifiers) }
                }
            }
            let candidate = Candidate(index: index, accountID: release["accountId"] as? String)
            for id in identifiers { matches[platform, default: [:]][id, default: []].append(candidate) }
        }
        byPlatform = matches
    }

    func index(platform: String, workID: String, accountID: String?) -> Int? {
        guard let candidates = byPlatform[platform]?[workID] else { return nil }
        var match: Int?
        for candidate in candidates {
            if let accountID, let releaseAccountID = candidate.accountID, releaseAccountID != accountID { continue }
            if match != nil { return nil }
            match = candidate.index
        }
        return match
    }
}
